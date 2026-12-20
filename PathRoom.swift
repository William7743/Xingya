import AppKit
import Foundation

enum PathRoomAction: Equatable {
    case send(String), stop
    case invent, rate(Bool), memory(Bool)
}

struct PathRoomState {
    var source = ""
    var plannedLeft = [SIMD3<Float>]()
    var plannedRight = [SIMD3<Float>]()
    var measuredLeft = [SIMD3<Float>]()
    var measuredRight = [SIMD3<Float>]()
    var progress: Float?
    var busy = false
    var notice = ""
    var errorMM: Float?
    var duration: Double?
    var canRate = false
    var ratings = 0
    var preferenceSaved = false
    var hasSavedPreference = false
    var isOriginal = false
    var autonomous = false
}

private enum PathInk {
    static func color(_ value: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: alpha)
    }
    static let background = color(0x101426)
    static let card = color(0x1A2137)
    static let edge = color(0x34405B)
    static let text = color(0xF1F2FF)
    static let muted = color(0xB1BBD3)
    static let dim = color(0x8897B6)
    static let mint = color(0x8AEADA)
    static let lavender = color(0xC1B4FA)
    static let pink = color(0xF3A8CD)

    static func box(_ rect: NSRect, radius: CGFloat = 12) -> NSBezierPath {
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    }
    static func fill(_ rect: NSRect, color: NSColor, radius: CGFloat = 12,
                     border: NSColor? = nil) {
        let shape = box(rect.insetBy(dx: 0.5, dy: 0.5), radius: radius)
        color.setFill()
        shape.fill()
        if let border {
            border.setStroke()
            shape.lineWidth = 1
            shape.stroke()
        }
    }
    static func text(_ value: String, rect: NSRect, size: CGFloat,
                     color: NSColor, weight: NSFont.Weight = .regular,
                     align: NSTextAlignment = .left, wrap: Bool = false,
                     mono: Bool = false) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = align
        paragraph.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingTail
        let font = mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) :
                          NSFont.systemFont(ofSize: size, weight: weight)
        (value as NSString).draw(in: rect, withAttributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph
        ])
    }
    static func line(_ a: NSPoint, _ b: NSPoint, color: NSColor, width: CGFloat = 1) {
        let path = NSBezierPath()
        path.move(to: a)
        path.line(to: b)
        path.lineWidth = width
        color.setStroke()
        path.stroke()
    }
    static func dot(_ p: NSPoint, radius: CGFloat, color: NSColor) {
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: p.x-radius, y: p.y-radius,
                                    width: radius*2, height: radius*2)).fill()
    }
}

private final class PathRoomRoot: NSView {
    var arrange: ((NSSize) -> Void)?
    override var isFlipped: Bool { true }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }
    override func layout() {
        super.layout()
        arrange?(bounds.size)
    }
    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(rect: bounds)
        NSGradient(starting: PathInk.color(0x1B2035), ending: PathInk.background)?
            .draw(in: shape, angle: 90)
    }
}

private final class PathKey: NSButton {
    enum Tone { case primary, quiet, stop, invent, confirm }
    var tone: Tone
    var compact: Bool
    private var hover = false
    private var tracking: NSTrackingArea?

    init(_ title: String, tone: Tone = .quiet, compact: Bool = false) {
        self.tone = tone
        self.compact = compact
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .none
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError("Programmatic panel") }
    override var acceptsFirstResponder: Bool { isEnabled }
    override func accessibilityPerformPress()->Bool {
        guard isEnabled else {return false}
        performClick(nil)
        return true
    }
    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        needsDisplay = true
        return result
    }
    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        needsDisplay = true
        return result
    }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }
    override func resetCursorRects() {
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }
    override func draw(_ dirtyRect: NSRect) {
        let lit = isEnabled && (hover || isHighlighted)
        let fill: NSColor, fg: NSColor, edge: NSColor
        if !isEnabled {
            fill = PathInk.color(0x1C2335)
            fg = PathInk.color(0x75839D)
            edge = PathInk.color(0x303A50)
        } else {
            switch tone {
            case .primary:
                fill = lit ? PathInk.color(0xB8F7E9) : PathInk.mint
                fg = PathInk.color(0x102C32)
                edge = fill
            case .stop:
                fill = PathInk.color(lit ? 0x59384F : 0x382A42)
                fg = PathInk.pink
                edge = PathInk.color(0x835674)
            case .quiet:
                fill = PathInk.color(lit ? 0x353C57 : 0x222B42)
                fg = PathInk.text
                edge = PathInk.color(lit ? 0x7182A8 : 0x41506D)
            case .invent:
                fill=PathInk.color(lit ? 0x564A74:0x3B3458)
                fg=PathInk.lavender
                edge=PathInk.color(lit ? 0xC1B4FA:0x897CB1)
            case .confirm:
                fill=PathInk.color(lit ? 0x874664:0x683D58)
                fg=PathInk.color(0xFFE6F3)
                edge=PathInk.pink
            }
        }
        let highlighted = window?.isKeyWindow == true && window?.firstResponder === self
        PathInk.fill(bounds, color: fill, radius: compact ? 8 : 11,
                     border: highlighted && isEnabled ? PathInk.lavender : edge)
        let font: CGFloat = compact ? 11.8 : 13.6
        PathInk.text(title, rect: NSRect(x: 3, y: (bounds.height-19)/2, width: max(1,bounds.width-6), height: 19),
                     size: font, color: fg, weight: .semibold, align: .center)
    }
}

private final class PathPreferenceCard: NSView {
    override var isFlipped:Bool { true }
    override func draw(_ dirtyRect:NSRect) {
        PathInk.fill(bounds,color:PathInk.color(0x1A2236),radius:11,border:PathInk.edge)
    }
}

private final class PathPlot: NSView {
    let left: Bool
    private var planned = [SIMD3<Float>]()
    private var measured = [SIMD3<Float>]()
    private var lastTip: SIMD3<Float>?

    init(left: Bool) {
        self.left = left
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    required init?(coder: NSCoder) { fatalError("Programmatic panel") }
    override var isFlipped: Bool { true }

    func update(planned: [SIMD3<Float>], measured: [SIMD3<Float>]) {
        self.planned = planned
        self.measured = measured
        lastTip = measured.last.flatMap { Self.valid($0) ? $0 : nil }
        let hand = left ? "左手，画面右侧" : "右手，画面左侧"
        let depth = lastTip.map { String(format: "食指深度 z %+.2f", abs($0.z)<0.005 ? 0.0:Double($0.z)) } ?? "暂无实测"
        setAccessibilityLabel("\(hand)。x 正向为该手外侧，y 向上，z 向观众。计划 \(planned.count) 点，实测 \(measured.count) 点。\(depth)")
        needsDisplay = true
    }

    private static func valid(_ point: SIMD3<Float>) -> Bool {
        point.x.isFinite && point.y.isFinite && point.z.isFinite &&
        abs(point.x) < 2 && abs(point.y) < 2 && abs(point.z) < 2
    }
    static func projection(_ point: SIMD3<Float>, left: Bool, in plot: NSRect) -> NSPoint {
        let horizontal: CGFloat = left ? 1 : -1
        return NSPoint(x: plot.midX + horizontal*CGFloat(point.x)*plot.width/2,
                       y: plot.midY - CGFloat(point.y)*plot.height/2)
    }

    /// Downsample only for display. Missing or invalid points break the line.
    /// A capped number of screen vertices is enough for the small panel.
    private func path(_ points: [SIMD3<Float>], plot: NSRect) -> NSBezierPath {
        let result = NSBezierPath()
        guard !points.isEmpty else { return result }
        let step = max(1, Int(ceil(Double(points.count) / 720)))
        var connected = false
        for i in points.indices {
            let p = points[i]
            guard Self.valid(p) else { connected = false; continue }
            if connected && i % step != 0 && i != points.count-1 { continue }
            let xy = Self.projection(p, left:left, in:plot)
            if connected { result.line(to: xy) }
            else { result.move(to: xy); connected = true }
        }
        result.lineJoinStyle = .round
        result.lineCapStyle = .round
        return result
    }

    override func draw(_ dirtyRect: NSRect) {
        PathInk.fill(bounds, color: PathInk.card, radius: 13, border: PathInk.edge)
        let w = bounds.width, h = bounds.height
        PathInk.text(left ? "左手" : "右手", rect: NSRect(x: 11,y: 10,width: w-22,height: 19),
                     size: 14.2, color: PathInk.text, weight: .semibold)
        let compactPlot = h<155
        let chartTop:CGFloat = compactPlot ? 27:33
        let chartReserve:CGFloat = compactPlot ? 58:63
        let side = min(w-24, h-chartReserve)
        guard side >= 12 else { return }
        let plot = NSRect(x: (w-side)/2, y: chartTop+(h-chartReserve-side)/2, width: side, height: side)
        let backdrop = PathInk.box(plot.insetBy(dx: -5,dy: -5), radius: 10)
        PathInk.color(0x11172B).setFill()
        backdrop.fill()
        PathInk.color(0x3B4766).setStroke()
        backdrop.lineWidth = 0.8
        backdrop.stroke()

        for value in [-1.0, -0.5, 0.0, 0.5, 1.0] {
            let x = plot.midX + CGFloat(value)*plot.width/2
            let y = plot.midY + CGFloat(value)*plot.height/2
            let ink = value == 0 ? PathInk.color(0x7485B1,0.51) : PathInk.color(0x536484,0.25)
            PathInk.line(NSPoint(x:x,y:plot.minY), NSPoint(x:x,y:plot.maxY), color:ink)
            PathInk.line(NSPoint(x:plot.minX,y:y), NSPoint(x:plot.maxX,y:y), color:ink)
        }
        let axis = PathInk.color(0xA3B3D1,0.78)
        let positiveX = left ? plot.maxX : plot.minX
        let sign: CGFloat = left ? 1 : -1
        PathInk.line(NSPoint(x:positiveX-5*sign,y:plot.midY-3),NSPoint(x:positiveX,y:plot.midY),color:axis)
        PathInk.line(NSPoint(x:positiveX-5*sign,y:plot.midY+3),NSPoint(x:positiveX,y:plot.midY),color:axis)
        PathInk.line(NSPoint(x:plot.midX-3,y:plot.minY+5),NSPoint(x:plot.midX,y:plot.minY),color:axis)
        PathInk.line(NSPoint(x:plot.midX+3,y:plot.minY+5),NSPoint(x:plot.midX,y:plot.minY),color:axis)
        PathInk.text("+y", rect:NSRect(x:plot.midX+5,y:plot.minY+2,width:22,height:14),size:10,color:PathInk.dim)
        let xLabel = left ? positiveX-22 : positiveX+2
        PathInk.text("+x",rect:NSRect(x:xLabel,y:plot.midY+3,width:22,height:14),size:10,color:PathInk.dim,
                     align:left ? .right : .left)

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: plot.insetBy(dx:-1,dy:-1)).addClip()
        if !planned.isEmpty {
            let guide = path(planned,plot:plot)
            guide.lineWidth = 1.6
            guide.setLineDash([4,4],count:2,phase:0)
            PathInk.lavender.withAlphaComponent(0.48).setStroke()
            guide.stroke()
            if let first=planned.first,Self.valid(first) {
                PathInk.dot(Self.projection(first,left:left,in:plot),radius:2.7,color:PathInk.lavender.withAlphaComponent(0.65))
            }
        }
        if !measured.isEmpty {
            let trace = path(measured,plot:plot)
            trace.lineWidth = 7.5
            PathInk.mint.withAlphaComponent(0.13).setStroke()
            trace.stroke()
            trace.lineWidth = 2.5
            PathInk.mint.setStroke()
            trace.stroke()
            if let lastTip {
                let current = Self.projection(lastTip,left:left,in:plot)
                PathInk.dot(current,radius:6.4,color:PathInk.mint.withAlphaComponent(0.22))
                PathInk.dot(current,radius:3.4,color:PathInk.color(0xD8FFF4))
            }
        } else if planned.isEmpty {
            PathInk.text("等待轨迹",rect:NSRect(x:plot.minX,y:plot.midY-21,width:plot.width,height:18),
                         size:11,color:PathInk.dim,align:.center)
        }
        NSGraphicsContext.restoreGraphicsState()
        let depth = lastTip.map { String(format: "z %+.2f",abs($0.z)<0.005 ? 0.0:Double($0.z)) } ?? "z —"
        let range = left ? "外侧 →" : "← 外侧"
        PathInk.text(range,rect:NSRect(x:11,y:h-24,width:max(1,w-71),height:16),
                     size:11,color:PathInk.dim)
        PathInk.text(depth,rect:NSRect(x:w-65,y:h-24,width:53,height:16),
                     size:11,color:PathInk.muted,align:.right,mono:true)
    }
}

private final class PathReadouts: NSView {
    private var values = ["—","—","—"]
    private var progress: Float?
    override var isFlipped: Bool { true }
    func update(_ state: PathRoomState) {
        let duration = state.duration.flatMap { $0.isFinite && $0>0 ? String(format:"%.2f s",$0) : nil } ?? "—"
        let error = state.errorMM.flatMap { $0.isFinite && $0>=0 ? String(format:"%.2f mm",Double($0)) : nil } ?? "—"
        let fraction = state.progress.flatMap { $0.isFinite ? max(0,min(1,$0)) : nil }
        let done = fraction.map { String(format:"%.0f%%",Double($0)*100) } ?? "—"
        let updated=[duration,error,done]
        if updated != values || fraction != progress { needsDisplay=true }
        values=updated
        progress=fraction
        setAccessibilityLabel("路径时长 \(duration)，实测均方根误差 \(error)，进度 \(done)")
    }
    override func draw(_ dirtyRect:NSRect) {
        PathInk.fill(bounds,color:PathInk.card,radius:11,border:PathInk.edge)
        let cell = bounds.width/3
        let compact = bounds.width < 410
        let label: CGFloat = compact ? 10.0 : 11.3
        let value: CGFloat = compact ? 13.4 : 16.4
        let names = ["路径时长","实测误差","进度"]
        for i in 0..<3 {
            let x = CGFloat(i)*cell
            if i > 0 { PathInk.line(NSPoint(x:x,y:8),NSPoint(x:x,y:bounds.height-8),color:PathInk.edge) }
            PathInk.text(names[i],rect:NSRect(x:x+11,y:5,width:cell-21,height:14),
                         size:label,color:PathInk.dim)
            PathInk.text(values[i],rect:NSRect(x:x+11,y:19,width:cell-21,height:21),
                         size:value,color:i==1 ? PathInk.mint : PathInk.text,weight:.semibold,mono:true)
        }
        if let progress {
            let bar = NSRect(x:2*cell+11,y:bounds.height-6,width:cell-22,height:2)
            PathInk.color(0x435170).setFill()
            NSBezierPath(roundedRect:bar,xRadius:1,yRadius:1).fill()
            if progress>0 {
                PathInk.mint.setFill()
                NSBezierPath(roundedRect:NSRect(x:bar.minX,y:bar.minY,width:bar.width*CGFloat(progress),height:bar.height),xRadius:1,yRadius:1).fill()
            }
        }
    }
}

private final class PathNotice: NSView {
    var message = "" {
        didSet {
            guard message != oldValue else { return }
            toolTip=message
            setAccessibilityLabel(message)
            needsDisplay=true
        }
    }
    private func fitted(_ text:String,rect:NSRect,font:CGFloat)->String {
        let para=NSMutableParagraphStyle()
        para.lineBreakMode = .byWordWrapping
        let attributes:[NSAttributedString.Key:Any] = [
            .font:NSFont.systemFont(ofSize:font,weight:.medium),.paragraphStyle:para
        ]
        func fits(_ value:String)->Bool {
            (value as NSString).boundingRect(with:NSSize(width:rect.width,height:10000),
                options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:attributes).height<=rect.height+0.5
        }
        if fits(text) {return text}
        let chars=Array(text.prefix(512))
        var lo=0,hi=chars.count
        while lo<hi {
            let mid=(lo+hi+1)/2
            if fits(String(chars.prefix(mid))+"…") {lo=mid}else{hi=mid-1}
        }
        return String(chars.prefix(lo))+"…"
    }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        PathInk.fill(bounds,color:PathInk.color(0x1A293B),radius:10,border:PathInk.color(0x365564))
        PathInk.dot(NSPoint(x:13,y:bounds.midY),radius:3,color:PathInk.mint)
        let font: CGFloat = bounds.width < 430 ? 11.7 : 12.5
        let rect = NSRect(x:24,y:6,width:max(1,bounds.width-34),height:max(1,bounds.height-12))
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect:rect).addClip()
        PathInk.text(fitted(message,rect:rect,font:font),rect:rect,size:font,color:PathInk.muted,weight:.medium,wrap:true)
        NSGraphicsContext.restoreGraphicsState()
    }
}

private final class PathBadge: NSView {
    var word = "待试跳"
    var busy = false
    override var isFlipped: Bool { true }
    func update(_ state:PathRoomState) {
        let next=state.busy ? (state.progress == nil ? (state.autonomous ? "创作中":"准备中") : "试跳中") :
            (state.progress==1 ? (state.canRate ? "可评价":"已完成"):"待试跳")
        if busy != state.busy || word != next {needsDisplay=true}
        busy=state.busy
        word=next
        setAccessibilityLabel(word)
    }
    override func draw(_ dirtyRect:NSRect) {
        let ink = busy ? PathInk.mint : PathInk.muted
        PathInk.fill(bounds,color:ink.withAlphaComponent(0.085),radius:bounds.height/2,border:ink.withAlphaComponent(0.45))
        PathInk.dot(NSPoint(x:13,y:bounds.midY),radius:3,color:ink)
        PathInk.text(word,rect:NSRect(x:21,y:(bounds.height-18)/2,width:bounds.width-27,height:18),
                     size:12,color:ink,weight:.semibold,align:.center)
    }
}

private final class PathFloatingPanel: NSPanel {
    var onEscape:(()->Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

/// The host owns compilation, safety, playback, and storage. This UI only
/// edits text, forwards explicit user actions, and draws supplied observations.
final class PathRoom: NSObject, NSWindowDelegate, NSTextViewDelegate {
    static let preferredSize = NSSize(width:620,height:712)
    private static let preferenceHeight:CGFloat = 92
    static let firstFormula = "@path both 12|0.32*cos(tau*t)|0.32*sin(tau*t)|0.18|0.39*sin(tau*t)|0.18*sin(2*tau*t)|0.18"
    static let spiralFormula = "@path both 14|(0.08+0.28*t)*cos(2*tau*t)|(0.08+0.28*t)*sin(2*tau*t)|0.12|(0.08+0.28*t)*cos(2*tau*t)|(0.08+0.28*t)*sin(2*tau*t)|0.12"

    private static let style: NSWindow.StyleMask = [.titled,.closable,.resizable,.fullSizeContentView]
    private let window: PathFloatingPanel
    private let root = PathRoomRoot(frame:.zero)
    private let title = NSTextField(labelWithString:"现场编舞")
    private let subtitle = NSTextField(labelWithString:"用一句中英文描述动作，观察计划与真实指尖。")
    private let badge = PathBadge()
    private let rightPlot = PathPlot(left:false)
    private let leftPlot = PathPlot(left:true)
    private let legend = NSTextField(labelWithString:"")
    private let readouts = PathReadouts()
    private let notice = PathNotice()
    private let mode = NSSegmentedControl(labels:["一句话","公式"],trackingMode:.selectOne,target:nil,action:nil)
    private let circleExample = PathKey("左圆右横八",compact:true)
    private let spiralExample = PathKey("对称螺旋",compact:true)
    private let inputLabel = NSTextField(labelWithString:"")
    private let adopt = PathKey("载入生成式",compact:true)
    private let editorScroll = NSScrollView()
    private let editor = NSTextView(frame:.zero)
    private let send = PathKey("生成并试跳",tone:.primary)
    private let stop = PathKey("停下",tone:.stop)
    private let footer = NSTextField(labelWithString:"")
    private let preferencesCard = PathPreferenceCard(frame:.zero)
    private let invent = PathKey("她自己编",tone:.invent,compact:true)
    private let like = PathKey("喜欢",compact:true)
    private let dislike = PathKey("不太喜欢",compact:true)
    private let save = PathKey("记住喜好",compact:true)
    private let clear = PathKey("清空喜好",compact:true)
    private let ratingLabel = NSTextField(labelWithString:"")
    private let memoryLabel = NSTextField(labelWithString:"")
    private let preferenceNote = NSTextField(labelWithString:"")
    private var state: PathRoomState
    private let onAction:(PathRoomAction)->Void
    var onClose:(()->Void)?
    var visible:Bool {window.isVisible}
    var reviewView:NSView {root}

    private var formulaMode = false
    static let circleWords = "左手画圆，右手画横八字"
    static let spiralWords = "双手画反向螺旋"
    private var naturalDraft = PathRoom.circleWords
    private var formulaDraft = PathRoom.firstFormula
    private var acceptedSource = ""
    private var formulaDirty = false
    private var ratedCurrent = false
    private var clearUntil:TimeInterval = 0
    private var clearTimer:Timer?
    private var changingText = false
    private var lastPaint = -100.0
    private var paintTicket = 0
    private var paintPending = false
    private let repaintInterval = 1.0/14.0

    init(state:PathRoomState,onAction:@escaping (PathRoomAction)->Void) {
        self.state=state
        self.onAction=onAction
        window = PathFloatingPanel(contentRect:NSRect(origin:.zero,size:Self.preferredSize),
                                   styleMask:Self.style,backing:.buffered,defer:false)
        super.init()
        configure()
        acceptSource(state.source)
        refreshPreferenceControls()
        paint()
    }
    deinit { clearTimer?.invalidate() }
    private func identify(_ view:NSView,_ name:String) {
        view.identifier=NSUserInterfaceItemIdentifier(name)
    }
    private func configure() {
        window.title = "星芽 · 现场编舞"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = PathInk.background
        window.appearance = NSAppearance(named:.darkAqua)
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.hidesOnDeactivate = false
        window.level = .floating
        window.sharingType = .none
        window.contentMinSize = NSSize(width:330,height:450+Self.preferenceHeight)
        window.delegate = self
        root.frame = NSRect(origin:.zero,size:Self.preferredSize)
        root.autoresizingMask = [.width,.height]
        window.contentView = root
        root.arrange = {[weak self] size in self?.arrange(size)}
        for field in [title,subtitle,legend,inputLabel,footer] {
            field.isSelectable = false
            field.lineBreakMode = .byTruncatingTail
            root.addSubview(field)
        }
        title.textColor=PathInk.text
        subtitle.textColor=PathInk.muted
        legend.textColor=PathInk.dim
        legend.maximumNumberOfLines=2
        legend.lineBreakMode = .byWordWrapping
        inputLabel.textColor=PathInk.muted
        identify(footer,"path-footer")
        footer.textColor=PathInk.dim
        footer.maximumNumberOfLines=2
        footer.lineBreakMode = .byWordWrapping

        for (view,id) in [(badge,"path-badge"),(rightPlot,"path-right-plot"),(leftPlot,"path-left-plot"),
                          (readouts,"path-readouts"),(notice,"path-notice")] as [(NSView,String)] {
            identify(view,id)
            view.setAccessibilityElement(true)
            view.setAccessibilityRole(.staticText)
            root.addSubview(view)
        }
        mode.segmentStyle = .rounded
        mode.selectedSegment = 0
        mode.target = self
        mode.action = #selector(modeChanged)
        mode.setAccessibilityLabel("输入方式")
        identify(mode,"path-mode")
        root.addSubview(mode)
        func key(_ button:PathKey,_ id:String,_ action:Selector,_ help:String) {
            identify(button,id)
            button.target=self
            button.action=action
            button.toolTip=help
            button.setAccessibilityHelp(help)
            root.addSubview(button)
        }
        key(circleExample,"path-circle-example",#selector(fillCircle),"填入左手圆、右手横八字示例。仅填写。")
        key(spiralExample,"path-spiral-example",#selector(fillSpiral),"填入对称螺旋示例。仅填写。")
        key(adopt,"path-adopt",#selector(adoptSource),"将最近通过编译的公式填入编辑器。")
        key(send,"path-send",#selector(sendPressed),"仅在明确点击按钮后提交当前输入。")
        key(stop,"path-stop",#selector(stopPressed),"停止当前试跳。")
        identify(preferencesCard,"path-preferences")
        root.addSubview(preferencesCard)
        preferencesCard.setAccessibilityElement(true)
        preferencesCard.setAccessibilityRole(.group)
        preferencesCard.setAccessibilityLabel("自主创作与喜好")
        key(invent,"path-invent",#selector(inventPressed),"让星芽自己选择并创作一段动作。可以随时停下，不改变草稿。")
        key(like,"path-like",#selector(likePressed),"喜欢这次完成的自主作品，反馈仅影响今后的自主选择。")
        key(dislike,"path-dislike",#selector(dislikePressed),"不太喜欢这次完成的自主作品，反馈仅影响今后的自主选择。")
        key(save,"path-save-preference",#selector(savePressed),"显式将现在的喜好保存到本机，之后的练习仍可使用。")
        key(clear,"path-clear-preference",#selector(clearPressed),"清除本机已记住及本轮喜好经验，需要两次确认。")
        for button in [invent,like,dislike,save,clear] {preferencesCard.addSubview(button)}
        for (label,id) in [(ratingLabel,"path-rating-count"),(memoryLabel,"path-memory-status"),
                           (preferenceNote,"path-preference-note")] {
            identify(label,id)
            label.isSelectable=false;label.lineBreakMode = .byTruncatingTail
            preferencesCard.addSubview(label)
        }
        ratingLabel.font=NSFont.systemFont(ofSize:11.7,weight:.medium)
        ratingLabel.textColor=PathInk.muted
        memoryLabel.font=NSFont.systemFont(ofSize:11.7,weight:.medium)
        memoryLabel.textColor=PathInk.muted
        preferenceNote.font=NSFont.systemFont(ofSize:11.1)
        preferenceNote.textColor=PathInk.dim
        editorScroll.drawsBackground=true
        editorScroll.backgroundColor=PathInk.color(0x141A2D)
        editorScroll.borderType = .noBorder
        editorScroll.hasVerticalScroller=true
        editorScroll.autohidesScrollers=true
        editorScroll.hasHorizontalScroller=false
        editorScroll.wantsLayer=true
        editorScroll.layer?.cornerRadius=9
        editorScroll.layer?.borderWidth=1
        editorScroll.layer?.borderColor=PathInk.color(0x455675).cgColor
        editorScroll.layer?.masksToBounds=true
        identify(editorScroll,"path-editor-scroll")
        editor.drawsBackground=true
        editor.backgroundColor=PathInk.color(0x141A2D)
        editor.textColor=PathInk.text
        editor.insertionPointColor=PathInk.mint
        editor.isRichText=false
        editor.importsGraphics=false
        editor.isAutomaticQuoteSubstitutionEnabled=false
        editor.isAutomaticDashSubstitutionEnabled=false
        editor.isAutomaticTextReplacementEnabled=false
        editor.isAutomaticSpellingCorrectionEnabled=false
        editor.isAutomaticLinkDetectionEnabled=false
        editor.allowsUndo=true
        editor.isVerticallyResizable=true
        editor.isHorizontallyResizable=false
        editor.autoresizingMask=[.width]
        editor.minSize=NSSize(width:0,height:0)
        editor.maxSize=NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        editor.textContainerInset=NSSize(width:9,height:8)
        editor.textContainer?.widthTracksTextView=true
        editor.delegate=self
        editor.setAccessibilityLabel("动作描述或可编辑数学公式")
        identify(editor,"path-editor")
        editorScroll.documentView=editor
        root.addSubview(editorScroll)
        window.initialFirstResponder=editor
        window.onEscape={[weak self] in
            guard let self else{return}
            if self.state.busy {self.stopPressed()} else {self.disarmClear()}
        }
        let chain:[NSView]=[mode,circleExample,spiralExample,editor,adopt,send,stop,invent,like,dislike,save,clear]
        for i in chain.indices {chain[i].nextKeyView=chain[(i+1)%chain.count]}
        displayDraft()
        arrange(root.bounds.size)
        window.center()
    }

    private func arrange(_ size:NSSize) {
        let w=size.width,h=size.height-Self.preferenceHeight
        let narrow=w<490,short=h<565
        let margin:CGFloat=narrow ? 15:23
        let content=max(0,w-2*margin)
        let badgeW:CGFloat=narrow ? 86:108
        title.font=NSFont.systemFont(ofSize:narrow ? 23:25,weight:.semibold)
        title.frame=NSRect(x:margin,y:short ? 24:27,width:max(1,content-badgeW-9),height:31)
        badge.frame=NSRect(x:w-margin-badgeW,y:short ? 26:30,width:badgeW,height:28)
        subtitle.font=NSFont.systemFont(ofSize:narrow ? 11.5:13,weight:.regular)
        subtitle.frame=NSRect(x:margin,y:short ? 56:63,width:content,height:20)

        let actionH:CGFloat=short ? 31:38
        let buttonY=h-(short ? 11:14)-actionH
        let editorH:CGFloat=short ? 46:71
        let editY=buttonY-(short ? 6:8)-editorH
        let inputLabelY=editY-19
        let modeY=inputLabelY-(short ? 28:32)
        let noticeH:CGFloat=short ? 33:44
        let noticeY=modeY-7-noticeH
        let metricsH:CGFloat=short ? 39:43
        let metricsY=noticeY-7-metricsH
        let legendH:CGFloat=narrow ? 27:19
        let legendY=metricsY-4-legendH
        let plotY:CGFloat=short ? 77:88
        let plotH=max(30,legendY-5-plotY)
        let gap:CGFloat=narrow ? 8:12
        let plotW=max(1,(content-gap)/2)
        rightPlot.frame=NSRect(x:margin,y:plotY,width:plotW,height:plotH)
        leftPlot.frame=NSRect(x:margin+plotW+gap,y:plotY,width:plotW,height:plotH)
        legend.font=NSFont.systemFont(ofSize:narrow ? 10.3:11.5)
        legend.stringValue = narrow ?
            "淡紫虚线 计划 · 薄荷实线 实测 · −1…+1\n+x 各手向外 · +y 向上 · +z 向观众（仅 xy）" :
            "淡紫虚线 计划 · 薄荷实线 实测   ｜   +x 各手向外 · +y 向上 · +z 向观众（xy 投影，−1…+1）"
        legend.frame=NSRect(x:margin,y:legendY,width:content,height:legendH)
        readouts.frame=NSRect(x:margin,y:metricsY,width:content,height:metricsH)
        notice.frame=NSRect(x:margin,y:noticeY,width:content,height:noticeH)

        let modeWidth:CGFloat=narrow ? 112:145
        let circleWidth:CGFloat=narrow ? min(86,(content-modeWidth-14)*0.52):119
        let spiralWidth:CGFloat=narrow ? max(45,content-modeWidth-circleWidth-14):106
        mode.frame=NSRect(x:margin,y:modeY,width:modeWidth,height:26)
        spiralExample.frame=NSRect(x:w-margin-spiralWidth,y:modeY,width:spiralWidth,height:26)
        circleExample.frame=NSRect(x:spiralExample.frame.minX-6-circleWidth,y:modeY,width:circleWidth,height:26)
        adopt.frame=NSRect(x:w-margin-91,y:inputLabelY,width:91,height:18)
        inputLabel.font=NSFont.systemFont(ofSize:narrow ? 10.3:11.5)
        inputLabel.frame=NSRect(x:margin,y:inputLabelY+1,width:content-(adopt.isHidden ? 0:99),height:17)
        editorScroll.frame=NSRect(x:margin,y:editY,width:content,height:editorH)
        editor.frame.size.width=editorScroll.contentSize.width
        editor.textContainer?.containerSize=NSSize(width:editorScroll.contentSize.width,
                                                   height:CGFloat.greatestFiniteMagnitude)
        let stopW:CGFloat=narrow ? 72:101
        let sendW:CGFloat=narrow ? min(150,max(112,content-stopW-gap-105)):164
        stop.frame=NSRect(x:w-margin-stopW,y:buttonY,width:stopW,height:actionH)
        send.frame=NSRect(x:stop.frame.minX-gap-sendW,y:buttonY,width:sendW,height:actionH)
        footer.font=NSFont.systemFont(ofSize:narrow ? 10.2:11.5)
        footer.stringValue=formulaMode ?
            (narrow ? "本机检查\n按键后执行":"本机检查，按键后执行") :
            (narrow ? "优先本机\n复杂描述会发给模型":"优先本机，复杂描述会发给模型")
        footer.frame=NSRect(x:margin,y:buttonY+(narrow ? 1:10),
                            width:max(1,send.frame.minX-margin-8),height:narrow ? actionH-1:17)
        let cardW=content
        preferencesCard.frame=NSRect(x:margin,y:h-1,width:cardW,height:86)
        let inset:CGFloat=8,controlGap:CGFloat=5
        let small=cardW<430
        let inventW:CGFloat=small ? 82:110
        let likeW:CGFloat=small ? 48:64
        let dislikeW:CGFloat=small ? 73:88
        invent.frame=NSRect(x:inset,y:7,width:inventW,height:25)
        dislike.frame=NSRect(x:cardW-inset-dislikeW,y:7,width:dislikeW,height:25)
        like.frame=NSRect(x:dislike.frame.minX-controlGap-likeW,y:7,width:likeW,height:25)
        ratingLabel.alignment=small ? .center:.right
        ratingLabel.frame=NSRect(x:invent.frame.maxX+controlGap,y:12,
            width:max(1,like.frame.minX-invent.frame.maxX-2*controlGap),height:17)
        let memoryW:CGFloat=small ? 82:110
        clear.frame=NSRect(x:cardW-inset-memoryW,y:36,width:memoryW,height:25)
        save.frame=NSRect(x:clear.frame.minX-controlGap-memoryW,y:36,width:memoryW,height:25)
        memoryLabel.frame=NSRect(x:inset,y:41,width:max(1,save.frame.minX-inset-controlGap),height:17)
        preferenceNote.frame=NSRect(x:inset,y:66,width:cardW-2*inset,height:17)
        for v in [rightPlot,leftPlot,readouts,notice,badge,send,stop,circleExample,spiralExample,adopt] {
            v.needsDisplay=true
        }
        for v in [preferencesCard,invent,like,dislike,save,clear] {v.needsDisplay=true}
    }

    private func currentText() -> String { editor.string }
    private func preserveDraft() {
        if formulaMode { formulaDraft=currentText() }
        else { naturalDraft=currentText() }
    }
    private func displayDraft() {
        changingText=true
        editor.font=formulaMode ? NSFont.monospacedSystemFont(ofSize:12,weight:.regular) :
                                 NSFont.systemFont(ofSize:14,weight:.regular)
        editor.string=formulaMode ? formulaDraft:naturalDraft
        editor.setSelectedRange(NSRange(location:0,length:0))
        changingText=false
        updateEditorControls()
    }
    private func updateEditorControls() {
        let hasOtherSource=formulaMode && !acceptedSource.isEmpty && formulaDraft != acceptedSource
        adopt.isHidden = !hasOtherSource
        if formulaMode {
            let compiled = formulaDraft==acceptedSource && !acceptedSource.isEmpty
            inputLabel.stringValue=compiled ? "已编译 · 可编辑 · t 0→1" : "公式 · @path 手 秒数 | x | y | z"
            inputLabel.toolTip="语法：@path left、right 或 both 加秒数和 x|y|z；both 时依次为左手 x|y|z、右手 x|y|z。t 从 0 到 1；单行公式可自动折行显示。"
            send.title="按公式试跳"
            footer.toolTip="公式在本机检查；按「按公式试跳」后才执行。t 从 0 到 1，both 先左手再右手。"; footer.setAccessibilityLabel("本机检查，按键后执行")
        }else{
            inputLabel.stringValue=state.isOriginal ? "下一段 · 中文或 English":"中文或 English 动作描述"
            inputLabel.toolTip="输入想让星芽尝试的双手或单手动作。"
            send.title="生成并试跳"
            footer.toolTip="优先使用本机生成。复杂描述需要在线模型时，仅发送本次动作描述，不发送对话记录或传感器内容，工具未开启。"; footer.setAccessibilityLabel("优先本机，复杂描述会发给模型")
        }
        send.setAccessibilityLabel(send.title)
        send.isEnabled = !state.busy && !currentText().trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        stop.isEnabled = state.busy
        root.needsLayout=true
        send.needsDisplay=true
        stop.needsDisplay=true
    }
    func textDidChange(_ notification:Notification) {
        guard !changingText else { return }
        disarmClear()
        preserveDraft()
        if formulaMode { formulaDirty = true }
        updateEditorControls()
    }
    @objc private func modeChanged() {
        disarmClear()
        preserveDraft()
        formulaMode=mode.selectedSegment==1
        displayDraft()
    }
    @objc private func fillCircle() {
        fill(natural:Self.circleWords,formula:Self.firstFormula)
    }
    @objc private func fillSpiral() {
        fill(natural:Self.spiralWords,formula:Self.spiralFormula)
    }
    private func fill(natural:String,formula:String) {
        disarmClear()
        if formulaMode { formulaDraft=formula; formulaDirty=true }
        else { naturalDraft=natural }
        displayDraft()
    }
    @objc private func adoptSource() {
        guard formulaMode,!acceptedSource.isEmpty else { return }
        disarmClear()
        formulaDraft=acceptedSource
        formulaDirty=false
        displayDraft()
    }
    @objc private func sendPressed() {
        guard !state.busy,!currentText().trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return}
        disarmClear()
        preserveDraft()
        if formulaMode {formulaDirty=false}
        onAction(.send(currentText()))
    }
    @objc private func stopPressed() {
        guard state.busy else {return}
        disarmClear()
        onAction(.stop)
    }

    private var ratingAllowed:Bool { !state.busy && state.isOriginal && state.canRate && !ratedCurrent }
    private var saveAllowed:Bool { !state.busy && state.ratings>0 && !state.preferenceSaved }
    private var clearAllowed:Bool { !state.busy && (state.ratings>0 || state.hasSavedPreference) }
    private var clearArmed:Bool { clearUntil > ProcessInfo.processInfo.systemUptime }

    private func refreshPreferenceControls() {
        invent.isEnabled = !state.busy
        like.isEnabled=ratingAllowed;dislike.isEnabled=ratingAllowed
        save.isEnabled=saveAllowed;clear.isEnabled=clearAllowed
        save.title=state.preferenceSaved ? "已记住":"记住喜好"
        clear.title=clearArmed ? "确定清空":"清空喜好"
        clear.tone=clearArmed ? .confirm:.quiet
        let count=max(0,state.ratings)
        ratingLabel.stringValue="反馈 \(count) 次"
        let ratingHelp=ratingAllowed ? "本次自主动作已完成，可以评价一次。":"仅可评价已完成的自主作品，每次演示限一次。"
        ratingLabel.toolTip="累计反馈 \(count) 次。"+ratingHelp
        ratingLabel.setAccessibilityLabel(ratingLabel.toolTip)
        memoryLabel.stringValue=state.preferenceSaved ? "喜好已记住":
            (state.hasSavedPreference ? "有新反馈未记住":(count>0 ? "喜好未记住":"尚无喜好"))
        memoryLabel.textColor=state.preferenceSaved ? PathInk.mint:PathInk.muted
        memoryLabel.toolTip=memoryLabel.stringValue
        preferenceNote.stringValue=clearArmed ? "再点「确定清空」，清除本机喜好。":"只影响以后自主选择；仅手动记住才保留。"
        preferenceNote.textColor=clearArmed ? PathInk.pink:PathInk.dim
        preferenceNote.toolTip=clearArmed ? "再点「确定清空」，清除本轮和已保存的本机喜好。":"喜好只影响星芽以后自主选择的动作，只有主动记住才会保存供下次使用。"
        preferenceNote.setAccessibilityLabel(preferenceNote.toolTip)
        for button in [invent,like,dislike,save,clear] {
            button.setAccessibilityLabel(button.title);button.needsDisplay=true
        }
    }
    private func disarmClear() {
        guard clearUntil != 0 || clearTimer != nil else{return}
        clearUntil=0;clearTimer?.invalidate();clearTimer=nil
        refreshPreferenceControls()
    }
    @objc private func inventPressed() {
        guard !state.busy else{return}
        disarmClear();preserveDraft();onAction(.invent)
    }
    @objc private func likePressed() { rateCurrent(true) }
    @objc private func dislikePressed() { rateCurrent(false) }
    private func rateCurrent(_ value:Bool) {
        guard ratingAllowed else{return}
        disarmClear();ratedCurrent=true;refreshPreferenceControls();onAction(.rate(value))
    }
    @objc private func savePressed() {
        guard saveAllowed else{return}
        disarmClear();onAction(.memory(true))
    }
    @objc private func clearPressed() {
        guard clearAllowed else{return}
        if clearArmed {disarmClear();onAction(.memory(false));return}
        clearUntil=ProcessInfo.processInfo.systemUptime+5
        clearTimer?.invalidate()
        clearTimer=Timer.scheduledTimer(withTimeInterval:5.1,repeats:false){[weak self] _ in self?.disarmClear()}
        refreshPreferenceControls()
    }

    private func acceptSource(_ source:String) {
        if source.isEmpty {
            guard !acceptedSource.isEmpty else {return}
            let old=acceptedSource
            acceptedSource=""
            if !formulaDirty && formulaDraft==old {
                formulaDraft=""
                if formulaMode {displayDraft()}
            }
            if formulaMode {updateEditorControls()}
            return
        }
        guard source.hasPrefix("@path "),source != acceptedSource else { return }
        acceptedSource=source
        if !formulaDirty {
            formulaDraft=source
            if formulaMode {displayDraft()}
        }
        if formulaMode {updateEditorControls()}
    }

    func update(_ next:PathRoomState) {
        if !Thread.isMainThread {
            DispatchQueue.main.async {[weak self] in self?.update(next)}
            return
        }
        let transition = next.busy != state.busy || next.source != state.source || next.autonomous != state.autonomous
        let preferenceTransition=next.busy != state.busy || next.canRate != state.canRate ||
            next.isOriginal != state.isOriginal || next.ratings != state.ratings ||
            next.preferenceSaved != state.preferenceSaved || next.hasSavedPreference != state.hasSavedPreference
        if (!state.busy && next.busy) || (!state.canRate && next.canRate) { ratedCurrent=false }
        state=next
        if transition || preferenceTransition {disarmClear();refreshPreferenceControls()}
        if transition || preferenceTransition {
            acceptSource(next.source)
            updateEditorControls()
        }
        let t=ProcessInfo.processInfo.systemUptime
        if transition || t-lastPaint>=repaintInterval {
            paint()
        }else if !paintPending {
            paintPending=true
            let ticket=paintTicket
            DispatchQueue.main.asyncAfter(deadline:.now()+max(0,repaintInterval-(t-lastPaint))) {[weak self] in
                guard let self,self.paintPending,self.paintTicket==ticket else {return}
                self.paint()
            }
        }
    }

    private func paint() {
        lastPaint=ProcessInfo.processInfo.systemUptime
        paintTicket &+= 1
        paintPending=false
        badge.update(state)
        rightPlot.update(planned:state.plannedRight,measured:state.measuredRight)
        leftPlot.update(planned:state.plannedLeft,measured:state.measuredLeft)
        readouts.update(state)
        notice.message = state.notice.isEmpty ?
            (state.busy ? "正在准备或执行。可以随时停下。" : "选一个示例，或自己写一句话，再点击试跳。") :
            state.notice
    }

    static func placement(near anchor:NSRect,in area:NSRect)->NSRect {
        let gap:CGFloat=12
        let left=max(0,anchor.minX-area.minX-gap)
        let right=max(0,area.maxX-anchor.maxX-gap)
        let preferRight=anchor.midX<area.midX
        let useRight = preferRight && right>=preferredSize.width ? true :
            (!preferRight && left>=preferredSize.width ? false : right>=left)
        let space=useRight ? right:left
        let width=min(preferredSize.width,area.width,max(330,space))
        let height=min(preferredSize.height,max(1,area.height))
        let frame=NSWindow.frameRect(forContentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:style).size
        let bounded=NSSize(width:min(frame.width,area.width),height:min(frame.height,area.height))
        let planX=useRight ? anchor.maxX+gap:anchor.minX-bounded.width-gap
        return NSRect(x:max(area.minX,min(planX,area.maxX-bounded.width)),
                      y:max(area.minY,min(anchor.midY-bounded.height/2,area.maxY-bounded.height)),
                      width:bounded.width,height:bounded.height)
    }
    func show(near anchor:NSRect) {
        if !Thread.isMainThread {
            DispatchQueue.main.async {[weak self] in self?.show(near:anchor)}
            return
        }
        if let screen=NSScreen.screens.first(where:{$0.frame.contains(NSPoint(x:anchor.midX,y:anchor.midY))}) ?? NSScreen.main {
            window.setFrame(Self.placement(near:anchor,in:screen.visibleFrame),display:false)
            root.needsLayout=true
            root.layoutSubtreeIfNeeded()
        }
        paint()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        window.makeFirstResponder(editor)
    }
    func hide() {
        if !Thread.isMainThread {
            DispatchQueue.main.async {[weak self] in self?.hide()}
            return
        }
        disarmClear();window.orderOut(nil)
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {
        hide()
        onClose?()
        return false
    }
}
