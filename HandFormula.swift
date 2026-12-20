import Foundation

/// A bounded mathematical path compiler. It accepts no general executable
/// syntax and has no access to UI, files, services, tools or runtime state.
struct HandFormula {
    enum Side: String { case left, right, both }
    enum Problem: String, Error, Equatable {
        case prefix, header, length, duration, axisCount, syntax, number
        case complexity, division, phase, frequency, workspace, unprovedRange, tooFast

        var messageZH: String {
            switch self {
            case .prefix:return "数学路径必须以 @path 开头。"
            case .header:return "请指定 left、right 或 both，再指定请求的秒数。"
            case .length:return "数学路径过长，或含有非单行 ASCII 字符。"
            case .duration:return "请求时长必须在 1 到 14 秒之间。"
            case .axisCount:return "单手需要 3 条坐标公式，双手需要 6 条，分别用竖线分隔。"
            case .syntax:return "公式只接受有限十进制、t、pi、tau、四则运算、括号以及 sin/cos。"
            case .number:return "公式的常数或中间数值过大。"
            case .complexity:return "公式过于复杂，请缩短或简化。"
            case .division:return "除法分母必须是绝对值至少 0.05 的有限常数。"
            case .phase:return "sin/cos 的相位必须是 t 的线性函数或有限常数。"
            case .frequency:return "公式的频率或乘积谐波过高，请减少循环次数。"
            case .workspace:return "数学轨迹超出 [-1, 1] 的局部工作空间。"
            case .unprovedRange:return "无法验证整条数学轨迹均在局部工作空间内，请留出边界余量并简化。"
            case .tooFast:return "按速度、加速度、冲击或频率限制，无法在 14 秒内完成这条轨迹。"
            }
        }
        var messageEN: String {
            switch self {
            case .prefix:return "A mathematical path starts with @path."
            case .header:return "Choose left, right, or both, followed by the requested seconds."
            case .length:return "The path is too long or contains invalid non-ASCII or multiline input."
            case .duration:return "Requested duration must be between 1 and 14 seconds."
            case .axisCount:return "A single hand needs three coordinate expressions and both hands need six, separated by vertical bars."
            case .syntax:return "Use decimal numbers, t, pi, tau, arithmetic, parentheses, and sin/cos."
            case .number:return "A constant or intermediate value is too large."
            case .complexity:return "The expression is too complex. Please simplify it."
            case .division:return "The denominator must be a finite constant with magnitude at least 0.05."
            case .phase:return "A sin/cos phase must be affine in t or a finite constant."
            case .frequency:return "The expression or product harmonics have too many cycles."
            case .workspace:return "The mathematical path exceeds the local [-1, 1] workspace."
            case .unprovedRange:return "I cannot certify the whole path within the workspace. Leave margin and simplify the expressions."
            case .tooFast:return "This path cannot meet the speed, acceleration, jerk and frequency limits within 14 seconds."
            }
        }
    }

    /// Conservative per-hand vector-norm limits in local normalized units.
    /// Physical reach, collisions and the actual per-axis working dimensions
    /// remain the responsibility of the host's arm controller.
    struct Safety {
        let speedBound: Double
        let accelerationBound: Double
        let jerkBound: Double
        let frequencyHzBound: Double
        let effectiveCycles: Double
        let intervals: Int
        /// Each active expression's certified range, in the input order.
        let coordinateRanges: [ClosedRange<Double>]
    }

    let side: Side
    let duration: Double
    let requested: Double
    let safety: Safety
    private let expressions: [Node]

    // Constants shared by compile-time verification and the public clock.
    private static let speedLimit = 1.40
    private static let accelerationLimit = 7.0
    private static let jerkLimit = 64.0
    private static let frequencyLimit = 4.0
    private static let cycleLimit = 12.0
    private static let tau = 2 * Double.pi

    static func parse(_ text: String) -> Result<HandFormula, Problem> {
        do { return .success(try compile(text)) }
        catch let reason as Problem { return .failure(reason) }
        catch { return .failure(.syntax) }
    }

    /// Quintic easing makes normalized progress monotone and provides zero
    /// velocity and acceleration at the two endpoints. The unselected hand
    /// is returned as .zero; the caller acts only on hands selected by side.
    func sample(_ seconds: Double) -> (left: SIMD3<Float>, right: SIMD3<Float>) {
        let u: Double
        if seconds.isNaN || seconds <= 0 { u = 0 }
        else if seconds >= duration { u = 1 }
        else { u = seconds / duration }
        let t = Self.progress(u)
        func hand(_ start: Int) -> SIMD3<Float> {
            SIMD3(Float(expressions[start].value(t)),
                  Float(expressions[start + 1].value(t)),
                  Float(expressions[start + 2].value(t)))
        }
        switch side {
        case .left: return (hand(0), .zero)
        case .right: return (.zero, hand(0))
        case .both: return (hand(0), hand(3))
        }
    }

    private static func progress(_ s: Double) -> Double {
        if s <= 0 { return 0 }
        if s >= 1 { return 1 }
        return max(0, min(1, s*s*s * (10 + s*(-15 + 6*s))))
    }

    private static func compile(_ raw: String) throws -> HandFormula {
        guard raw.utf8.count <= 1024,
              raw.utf8.allSatisfy({ $0 >= 32 && $0 <= 126 }) else { throw Problem.length }
        let fields = raw.split(separator: "|", omittingEmptySubsequences: false)
        guard let header = fields.first else { throw Problem.prefix }
        let words = header.split(separator: " ", omittingEmptySubsequences: true)
        guard words.first == "@path" else { throw Problem.prefix }
        guard words.count == 3, let side = Side(rawValue: String(words[1])) else { throw Problem.header }
        guard let requested = decimal(Array(words[2].utf8)), (1...14).contains(requested) else { throw Problem.duration }
        let count = side == .both ? 6 : 3
        guard fields.count == count + 1 else { throw Problem.axisCount }
        var compiled: [Expression] = []
        var totalNodes = 0
        for field in fields.dropFirst() {
            let bytes = Array(field.utf8)
            guard !bytes.isEmpty, bytes.count <= 180 else { throw Problem.length }
            var parser = try Parser(bytes)
            let expression = try parser.parse()
            totalNodes += parser.nodeCount
            guard totalNodes <= 300 else { throw Problem.complexity }
            compiled.append(expression)
        }
        let band = compiled.map(\.band).max()!
        let cycles = band == 0 ? 0 : (band/tau).nextUp
        guard cycles <= cycleLimit + 0.000000001 else { throw Problem.frequency }
        let nodes = compiled.map(\.node)

        // Low-frequency paths receive 128 initial clock cells. Higher
        // bandwidth gets proportionally finer cells; every coordinate and
        // derivative bound is computed over whole intervals, not samples.
        let cells = max(128, min(512, Int(ceil(cycles * 40))))
        var proof = try verify(nodes, cycles: cycles, initialCells: cells)
        var need = requiredDuration(proof, cycles: cycles, requested: requested)
        // A narrowly borderline certificate may be improved by tighter cells,
        // but the compiler is still bounded, and cannot waive a safety limit.
        if need > 14 && need <= 15.5 && cells < 1024 {
            proof = try verify(nodes, cycles: cycles, initialCells: min(1024, cells*2))
            need = requiredDuration(proof, cycles: cycles, requested: requested)
        }
        guard need.isFinite, need <= 14 else { throw Problem.tooFast }
        let actual = need <= requested ? requested : min(14, ceil(need*100)/100)
        guard actual >= need else { throw Problem.tooFast }
        let timeSquared=(actual*actual).nextDown
        let timeCubed=(timeSquared*actual).nextDown
        func upperRatio(_ numerator:Double,_ denominator:Double)->Double{
            numerator==0 ? 0:(numerator/denominator).nextUp
        }
        let safety = Safety(
            speedBound: upperRatio(proof.speed,actual),
            accelerationBound: upperRatio(proof.acceleration,timeSquared),
            jerkBound: upperRatio(proof.jerk,timeCubed),
            frequencyHzBound: upperRatio(cycles==0 ? 0:(cycles*1.875).nextUp,actual),
            effectiveCycles: cycles,
            intervals: proof.accepted,
            coordinateRanges: proof.ranges.map { $0.lo...$0.hi }
        )
        guard safety.speedBound <= speedLimit,
              safety.accelerationBound <= accelerationLimit,
              safety.jerkBound <= jerkLimit,
              safety.frequencyHzBound <= frequencyLimit else { throw Problem.tooFast }
        return HandFormula(side: side, duration: actual, requested: requested, safety: safety, expressions: nodes)
    }

    private static func requiredDuration(_ p: Proof, cycles: Double, requested: Double) -> Double {
        let v=(p.speed/speedLimit).nextUp
        let a=sqrt((p.acceleration/accelerationLimit).nextUp).nextUp
        let j=cbrt((p.jerk/jerkLimit).nextUp).nextUp
        let f=((cycles*1.875).nextUp/frequencyLimit).nextUp
        // A tiny relative margin covers the final Double divisions and the
        // upward-rounded time-square/cube when a bound is exactly at a limit.
        return max(requested,max(v,a,j,f)*(1+2e-14))
    }

    // MARK: ASCII decimal scanner and bounded recursive-descent compiler

    private static func decimal(_ bytes: [UInt8]) -> Double? {
        guard !bytes.isEmpty, bytes.count <= 16 else { return nil }
        var decimalPoint = false, digits = 0
        for b in bytes {
            if b >= 48 && b <= 57 { digits += 1 }
            else if b == 46 && !decimalPoint { decimalPoint = true }
            else { return nil }
        }
        guard digits > 0, digits <= 14,
              let text = String(bytes: bytes, encoding: .ascii),
              let number = Double(text), number.isFinite else { return nil }
        return number
    }

    private enum Token: Equatable {
        case number(Double), t, pi, tau, sin, cos
        case plus, minus, times, slash, open, close, end
    }
    private struct Parser {
        private let tokens: [Token]
        private var cursor = 0
        private(set) var nodeCount = 0
        init(_ bytes: [UInt8]) throws {
            var tokens: [Token] = []
            var index = 0
            while index < bytes.count {
                let b = bytes[index]
                if b == 32 { index += 1; continue }
                if (48...57).contains(b) || b == 46 {
                    let begin = index
                    while index < bytes.count && ((48...57).contains(bytes[index]) || bytes[index] == 46) { index += 1 }
                    guard let n = HandFormula.decimal(Array(bytes[begin..<index])), n <= 512 else { throw Problem.number }
                    tokens.append(.number(n))
                } else if (97...122).contains(b) {
                    let begin = index
                    while index < bytes.count && (97...122).contains(bytes[index]) { index += 1 }
                    let word = String(bytes: bytes[begin..<index], encoding: .ascii)!
                    switch word {
                    case "t": tokens.append(.t)
                    case "pi": tokens.append(.pi)
                    case "tau": tokens.append(.tau)
                    case "sin": tokens.append(.sin)
                    case "cos": tokens.append(.cos)
                    default: throw Problem.syntax
                    }
                } else {
                    index += 1
                    switch b {
                    case 43: tokens.append(.plus)
                    case 45: tokens.append(.minus)
                    case 42: tokens.append(.times)
                    case 47: tokens.append(.slash)
                    case 40: tokens.append(.open)
                    case 41: tokens.append(.close)
                    default: throw Problem.syntax
                    }
                }
                guard tokens.count <= 128 else { throw Problem.complexity }
            }
            tokens.append(.end)
            self.tokens = tokens
        }
        var current: Token { tokens[cursor] }
        mutating func advance() { if cursor < tokens.count-1 { cursor += 1 } }
        mutating func charge() throws { nodeCount += 1; if nodeCount > 96 { throw Problem.complexity } }
        mutating func parse() throws -> Expression {
            let value = try sum(0)
            guard current == .end else { throw Problem.syntax }
            return value
        }
        mutating func sum(_ depth: Int) throws -> Expression {
            var a = try product(depth)
            while current == .plus || current == .minus {
                let op = current; advance()
                let b = try product(depth); try charge()
                a = try Expression.binary(op, a, b)
            }
            return a
        }
        mutating func product(_ depth: Int) throws -> Expression {
            var a = try unary(depth)
            while current == .times || current == .slash {
                let op = current; advance()
                let b = try unary(depth); try charge()
                a = try Expression.binary(op, a, b)
            }
            return a
        }
        mutating func unary(_ depth: Int) throws -> Expression {
            guard depth <= 14 else { throw Problem.complexity }
            if current == .plus || current == .minus {
                let op = current; advance(); try charge()
                let a = try unary(depth+1)
                return op == .minus ? try a.scaled(-1) : a
            }
            return try primary(depth)
        }
        mutating func primary(_ depth: Int) throws -> Expression {
            guard depth <= 14 else { throw Problem.complexity }
            let token = current; advance(); try charge()
            switch token {
            case .number(let v): return try Expression.affine(0, v)
            case .pi:return try Expression.affine(0, Double.pi)
            case .tau:return try Expression.affine(0, HandFormula.tau)
            case .t:return try Expression.affine(1, 0)
            case .open:
                let a=try sum(depth+1)
                guard current == .close else { throw Problem.syntax }
                advance(); return a
            case .sin, .cos:
                guard current == .open else { throw Problem.syntax }
                advance()
                let phase=try sum(depth+1)
                guard current == .close else { throw Problem.syntax }
                advance()
                return try Expression.trig(token, phase)
            default:throw Problem.syntax
            }
        }
    }

    private indirect enum Node {
        case affine(Double, Double)
        case sine(Double, Double), cosine(Double, Double)
        case add(Node, Node), subtract(Node, Node), multiply(Node, Node), scale(Node, Double)

        func value(_ t: Double) -> Double {
            switch self {
            case .affine(let a,let b): return a*t+b
            case .sine(let a,let b): return sin(a*t+b)
            case .cosine(let a,let b): return cos(a*t+b)
            case .add(let a,let b): return a.value(t)+b.value(t)
            case .subtract(let a,let b): return a.value(t)-b.value(t)
            case .multiply(let a,let b): return a.value(t)*b.value(t)
            case .scale(let a,let f): return a.value(t)*f
            }
        }

        func jet(_ t: Bound) -> Jet? {
            let result: Jet
            switch self {
            case .affine(let a,let b):
                result=Jet(v:t.scaled(a)+Bound(b),d1:Bound(a),d2:.zero,d3:.zero)
            case .sine(let a,let b):
                let phase=t.scaled(a)+Bound(b),s=phase.sine(),c=phase.cosine()
                let f=Bound(a),f2=f*f,f3=f2*f
                result=Jet(v:s,d1:c*f,d2:s*f2.scaled(-1),d3:c*f3.scaled(-1))
            case .cosine(let a,let b):
                let phase=t.scaled(a)+Bound(b),s=phase.sine(),c=phase.cosine()
                let f=Bound(a),f2=f*f,f3=f2*f
                result=Jet(v:c,d1:s*f.scaled(-1),d2:c*f2.scaled(-1),d3:s*f3)
            case .add(let a,let b):
                guard let x=a.jet(t),let y=b.jet(t) else{return nil}
                result=Jet(v:x.v+y.v,d1:x.d1+y.d1,d2:x.d2+y.d2,d3:x.d3+y.d3)
            case .subtract(let a,let b):
                guard let x=a.jet(t),let y=b.jet(t) else{return nil}
                result=Jet(v:x.v-y.v,d1:x.d1-y.d1,d2:x.d2-y.d2,d3:x.d3-y.d3)
            case .scale(let a,let f):
                guard let x=a.jet(t) else{return nil}
                result=Jet(v:x.v.scaled(f),d1:x.d1.scaled(f),d2:x.d2.scaled(f),d3:x.d3.scaled(f))
            case .multiply(let a,let b):
                guard let x=a.jet(t),let y=b.jet(t) else{return nil}
                result=Jet(v:x.v*y.v,
                           d1:x.d1*y.v+x.v*y.d1,
                           d2:x.d2*y.v+(x.d1*y.d1).scaled(2)+x.v*y.d2,
                           d3:x.d3*y.v+(x.d2*y.d1).scaled(3)+(x.d1*y.d2).scaled(3)+x.v*y.d3)
            }
            return result.valid ? result:nil
        }
    }

    private struct Expression {
        let node: Node
        let band: Double
        let depth: Int
        var linear: (a:Double,b:Double)? {
            if case .affine(let a,let b)=node {return(a,b)}
            return nil
        }
        var constant: Double? {
            if let p=linear,p.a==0{return p.b}
            return nil
        }

        static func affine(_ a: Double,_ b: Double)throws->Expression{
            // Intermediate affine coefficients are bounded even when a later
            // operation could cancel them.
            guard a.isFinite,b.isFinite,abs(a)<=4096,abs(b)<=4096 else{throw Problem.number}
            return Expression(node:.affine(a,b),band:0,depth:1)
        }
        static func checked(_ node:Node,_ band:Double,_ depth:Int)throws->Expression{
            guard depth<=24 else{throw Problem.complexity}
            guard band.isFinite,band<=HandFormula.tau*HandFormula.cycleLimit+1e-9 else{throw Problem.frequency}
            return Expression(node:node,band:band,depth:depth)
        }
        func scaled(_ f:Double)throws->Expression{
            guard f.isFinite,abs(f)<=4096 else{throw Problem.number}
            if f==0{return try Self.affine(0,0)}
            if f==1{return self}
            if let p=linear{return try Self.affine(p.a*f,p.b*f)}
            return try Self.checked(.scale(node,f),band,depth+1)
        }
        static func binary(_ op:Token,_ a:Expression,_ b:Expression)throws->Expression{
            switch op {
            case .plus, .minus:
                if let x=a.linear,let y=b.linear{
                    let sign:Double=op == .plus ? 1:-1
                    return try affine(x.a+sign*y.a,x.b+sign*y.b)
                }
                return try checked(op == .plus ? .add(a.node,b.node):.subtract(a.node,b.node),
                                   max(a.band,b.band),max(a.depth,b.depth)+1)
            case .times:
                if let c=a.constant{return try b.scaled(c)}
                if let c=b.constant{return try a.scaled(c)}
                let combined=a.band+b.band
                return try checked(.multiply(a.node,b.node),combined==0 ? 0:combined.nextUp,max(a.depth,b.depth)+1)
            case .slash:
                guard let divisor=b.constant,abs(divisor)>=0.05 else{throw Problem.division}
                return try a.scaled(1/divisor)
            default: throw Problem.syntax
            }
        }
        static func trig(_ op:Token,_ phase:Expression)throws->Expression {
            guard let p=phase.linear else{throw Problem.phase}
            guard abs(p.b)<=256 else{throw Problem.phase}
            guard abs(p.a)<=HandFormula.tau*HandFormula.cycleLimit+1e-9 else{throw Problem.frequency}
            if p.a==0{return try affine(0,op == .sin ? sin(p.b):cos(p.b))}
            return try checked(op == .sin ? .sine(p.a,p.b):.cosine(p.a,p.b),abs(p.a),1)
        }
    }

    // MARK: outward-rounded interval arithmetic and analytic jets

    private struct Bound {
        let lo:Double
        let hi:Double
        init(_ value:Double){lo=value;hi=value}
        init(_ lo:Double,_ hi:Double){self.lo=lo;self.hi=hi}
        static let zero=Bound(0)
        static let invalid=Bound(.nan,.nan)
        var valid:Bool{lo.isFinite && hi.isFinite && lo<=hi}
        var magnitude:Double{max(abs(lo),abs(hi))}
        static func outward(_ low:Double,_ high:Double)->Bound{
            guard low.isFinite,high.isFinite else{return .invalid}
            return Bound(low.nextDown,high.nextUp)
        }
        // Error-free residuals distinguish an exactly representable bound
        // (for example 0.5 + 0.5 == 1) from rounding toward the interior.
        // This lets exact boundary paths pass without granting any numeric
        // tolerance to a genuinely out-of-workspace expression.
        private static func sumBounds(_ a:Double,_ b:Double)->Bound {
            let value=a+b
            guard value.isFinite else{return .invalid}
            let split=value-a
            let residual=(a-(value-split))+(b-split)
            return Bound(residual<0 ? value.nextDown:value,
                         residual>0 ? value.nextUp:value)
        }
        private static func productBounds(_ a:Double,_ b:Double)->Bound {
            if a==0 || b==0{return .zero}
            let value=a*b
            guard value.isFinite else{return .invalid}
            if abs(value)<Double.leastNormalMagnitude{return outward(value,value)}
            let residual=fma(a,b,-value)
            return Bound(residual<0 ? value.nextDown:value,
                         residual>0 ? value.nextUp:value)
        }
        static func + (a:Bound,b:Bound)->Bound{
            guard a.valid,b.valid else{return .invalid}
            if a.lo==0 && a.hi==0{return b}
            if b.lo==0 && b.hi==0{return a}
            let low=sumBounds(a.lo,b.lo),high=sumBounds(a.hi,b.hi)
            return Bound(low.lo,high.hi)
        }
        static func - (a:Bound,b:Bound)->Bound{
            guard a.valid,b.valid else{return .invalid}
            if b.lo==0 && b.hi==0{return a}
            let low=sumBounds(a.lo,-b.hi),high=sumBounds(a.hi,-b.lo)
            return Bound(low.lo,high.hi)
        }
        static func * (a:Bound,b:Bound)->Bound{
            guard a.valid,b.valid else{return .invalid}
            if (a.lo==0 && a.hi==0) || (b.lo==0 && b.hi==0){return .zero}
            let ab=productBounds(a.lo,b.lo),ac=productBounds(a.lo,b.hi)
            let ad=productBounds(a.hi,b.lo),ae=productBounds(a.hi,b.hi)
            guard ab.valid,ac.valid,ad.valid,ae.valid else{return .invalid}
            return Bound(min(ab.lo,ac.lo,ad.lo,ae.lo),max(ab.hi,ac.hi,ad.hi,ae.hi))
        }
        func scaled(_ f:Double)->Bound{
            guard valid,f.isFinite else{return .invalid}
            if f==0 || (lo==0 && hi==0){return .zero}
            if f==1{return self}
            if f == -1{return Bound(-hi,-lo)}
            let a=Self.productBounds(lo,f),b=Self.productBounds(hi,f)
            guard a.valid,b.valid else{return .invalid}
            return Bound(min(a.lo,b.lo),max(a.hi,b.hi))
        }
        func intersect(_ b:Bound)->Bound{
            let a=Bound(max(lo,b.lo),min(hi,b.hi))
            return a.valid ? a:self
        }
        private func containsCritical(_ phase:Double)->Bool {
            // A few ulps of period-reduction slack, far below the phase cap,
            // conservatively include extrema near the interval boundary.
            let eps=2e-12,tau=HandFormula.tau
            return ceil((lo-phase-eps)/tau)<=floor((hi-phase+eps)/tau)
        }
        func sine()->Bound {
            guard valid else{return .invalid}
            if hi-lo>=HandFormula.tau{return Bound(-1,1)}
            let a=sin(lo),b=sin(hi)
            let low=containsCritical(-Double.pi/2) ? -1 : max(-1,min(a,b)-4e-15)
            let high=containsCritical(Double.pi/2) ? 1 : min(1,max(a,b)+4e-15)
            return Bound(low,high)
        }
        func cosine()->Bound {
            guard valid else{return .invalid}
            if hi-lo>=HandFormula.tau{return Bound(-1,1)}
            let a=cos(lo),b=cos(hi)
            let low=containsCritical(Double.pi) ? -1 : max(-1,min(a,b)-4e-15)
            let high=containsCritical(0) ? 1 : min(1,max(a,b)+4e-15)
            return Bound(low,high)
        }
    }
    private struct Jet {
        let v:Bound,d1:Bound,d2:Bound,d3:Bound
        var valid:Bool{
            v.valid && d1.valid && d2.valid && d3.valid &&
            v.magnitude<=1e6 && d1.magnitude<=1e9 &&
            d2.magnitude<=1e11 && d3.magnitude<=1e13
        }
    }
    private struct Proof {
        var ranges:[Bound]
        var speed=0.0,acceleration=0.0,jerk=0.0
        var accepted=0,visited=0
    }

    private static func clockDerivatives(_ lo:Double,_ hi:Double)->(Bound,Bound,Bound){
        func extremum(_ f:(Double)->Double,_ critical:[Double])->Bound{
            var low=min(f(lo),f(hi)),high=max(f(lo),f(hi))
            for s in critical where s>=lo && s<=hi{
                low=min(low,f(s));high=max(high,f(s))
            }
            // Padding accounts for the finite arithmetic in each polynomial.
            return Bound.outward(low-2e-12,high+2e-12)
        }
        let root=sqrt(3.0)
        let q1=extremum({s in 30*s*s*(1-s)*(1-s)},[0.5])
        let q2=extremum({s in 60*s*(1-s)*(1-2*s)},[(3-root)/6,(3+root)/6])
        let q3=extremum({s in 60*(1-6*s+6*s*s)},[0.5])
        return(q1,q2,q3)
    }

    private static func verify(_ nodes:[Node],cycles:Double,initialCells:Int)throws->Proof{
        var proof=Proof(ranges:Array(repeating:Bound(.infinity,-.infinity),count:nodes.count))
        let limit=1.0  // no workspace epsilon or output clipping
        let maxVisited=8192
        func certify(_ s0:Double,_ s1:Double,_ depth:Int)throws {
            proof.visited+=1
            guard proof.visited<=maxVisited else{throw Problem.unprovedRange}
            let t0=progress(s0),t1=progress(s1)
            let t=Bound(max(0,t0.nextDown-2e-15),min(1,t1.nextUp+2e-15))
            let middle=t.lo+(t.hi-t.lo)*0.5
            var jets:[Jet]=[];jets.reserveCapacity(nodes.count)
            var ranges:[Bound]=[];ranges.reserveCapacity(nodes.count)
            var uncertain=false
            for node in nodes{
                guard let j=node.jet(t) else{throw Problem.number}
                var r=j.v
                if r.lo < -limit || r.hi > limit{
                    // Intersect with the mean-value enclosure from a point
                    // evaluation. If derivative sign is certified, endpoint
                    // bounds are even tighter. A sample can refute, never
                    // alone certify, a continuous coordinate range.
                    guard let center=node.jet(Bound(middle)) else{throw Problem.number}
                    if center.v.lo>1 || center.v.hi < -1 {throw Problem.workspace}
                    r=r.intersect(center.v+j.d1*(t-Bound(middle)))
                    if j.d1.lo>=0 || j.d1.hi<=0{
                        guard let a=node.jet(Bound(t.lo)),let b=node.jet(Bound(t.hi)) else{throw Problem.number}
                        if a.v.lo>1 || a.v.hi < -1 || b.v.lo>1 || b.v.hi < -1{throw Problem.workspace}
                        r=r.intersect(Bound(min(a.v.lo,b.v.lo),max(a.v.hi,b.v.hi)))
                    }
                    if r.lo < -limit || r.hi > limit{uncertain=true}
                }
                jets.append(j);ranges.append(r)
            }
            if uncertain {
                guard depth<8,s1-s0>0.000001 else{throw Problem.unprovedRange}
                let midpoint=(s0+s1)*0.5
                try certify(s0,midpoint,depth+1);try certify(midpoint,s1,depth+1)
                return
            }
            proof.accepted+=1
            for i in ranges.indices{
                let r=ranges[i],prior=proof.ranges[i]
                proof.ranges[i]=Bound(min(prior.lo,r.lo),max(prior.hi,r.hi))
            }
            let (q1,q2,q3)=clockDerivatives(s0,s1)
            let q11=q1*q1,q111=q11*q1,q12=q1*q2
            for hand in 0..<(nodes.count/3){
                var v2=0.0,a2=0.0,j2=0.0
                for axis in 0..<3{
                    let j=jets[hand*3+axis]
                    let v=j.d1*q1
                    let a=j.d2*q11+j.d1*q2
                    let jerk=j.d3*q111+(j.d2*q12).scaled(3)+j.d1*q3
                    guard v.valid,a.valid,jerk.valid else{throw Problem.number}
                    func addSquare(_ total:Double,_ value:Double)->Double{
                        if value==0{return total}
                        return (total+(value*value).nextUp).nextUp
                    }
                    v2=addSquare(v2,v.magnitude);a2=addSquare(a2,a.magnitude);j2=addSquare(j2,jerk.magnitude)
                }
                proof.speed=max(proof.speed,v2==0 ? 0:sqrt(v2).nextUp)
                proof.acceleration=max(proof.acceleration,a2==0 ? 0:sqrt(a2).nextUp)
                proof.jerk=max(proof.jerk,j2==0 ? 0:sqrt(j2).nextUp)
            }
        }
        for i in 0..<initialCells{
            try certify(Double(i)/Double(initialCells),Double(i+1)/Double(initialCells),0)
        }
        return proof
    }
}
