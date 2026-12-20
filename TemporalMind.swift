import Foundation

// Requires only the StarVector, StarForecast and event/proposal types of
// StarMind.swift. No scene, target generator or simulation parameters here.
private typealias Vec = StarVector

/// All lags advance on a committed physical action, including a rejected label.
/// A cancelled request and a preview never advance physical time.
private struct Context {
    var last = Vec.zero, older = Vec.zero, observed = Vec.zero, trace = Vec.zero
    mutating func push(action: Vec, effect: Vec) {
        older = last
        last = action
        observed = effect
        trace = 0.5 * trace + 0.5 * action
    }
}

enum Lag: String, CaseIterable {
    case instant, action, observation, fading, delayed
    fileprivate func value(_ c: Context) -> Vec {
        switch self {
        case .instant: return .zero
        case .action: return c.last
        case .observation: return c.observed
        case .fading: return c.trace
        case .delayed: return c.older
        }
    }
}

// Same ten instantaneous features as the baseline. Each dynamic expert adds
// one two-dimensional history vector with a learned 2x2 linear response.
private func features(_ a: Vec) -> [Double] {
    let x = a.x, y = a.y
    return [0.22, x, y,
            0.12*(x*x-0.25), 0.16*x*y, 0.12*(y*y-0.25),
            0.10*x*(x*x-0.5), 0.13*y*(x*x-1/6.0),
            0.13*x*(y*y-1/6.0), 0.10*y*(y*y-0.5)]
}

private struct Estimate {
    let shift: Vec
    let epistemic2: Double
    let noise2: Double
    var total: Double { epistemic2 + noise2 }
}

private struct Expert {
    let lag: Lag
    private let n: Int
    private var weights: [Vec]
    private var p: [Double]
    private var noise2 = 0.020 * 0.020
    private let scale: Double

    init(_ lag: Lag) {
        self.lag = lag
        n = lag == .instant ? 10 : 12
        scale = lag == .fading ? 0.48 : 0.30
        weights = Array(repeating: .zero, count: n)
        p = Array(repeating: 0, count: n*n)
        for i in 0..<n { p[i*n+i] = 1 }
    }

    private func input(_ base: [Double], _ c: Context) -> [Double] {
        if lag == .instant { return base }
        let m = lag.value(c) * scale
        return base + [m.x,m.y]
    }

    private func projection(_ h: [Double]) -> [Double] {
        var g = [Double](repeating: 0, count: n)
        for i in 0..<n {
            var d = 0.0
            for j in 0..<n { d += p[i*n+j] * h[j] }
            g[i] = d
        }
        return g
    }

    private func assess(_ h: [Double], _ g: [Double]) -> Estimate {
        var shift = Vec.zero, v = 0.0
        for i in 0..<n {
            shift += weights[i] * h[i]
            v += g[i] * h[i]
        }
        return Estimate(shift: shift, epistemic2: max(0,v), noise2: noise2)
    }

    func predict(_ base: [Double], _ c: Context) -> Estimate {
        let h = input(base,c)
        return assess(h,projection(h))
    }

    /// Diagonal approximation to integrated posterior variance reduction.
    /// The weights are feature second moments on the disk, with a history
    /// term for unknown motion in the next task. No real test targets are used.
    private static let metric = [0.0484,0.25,0.25,0.00090,0.001067,0.00090,
                                 0.000156,0.000147,0.000147,0.000156,0.0225,0.0225]
    var coverageError2: Double {
        var v = 0.0
        for i in 0..<n { v += max(0,p[i*n+i])*Self.metric[i] }
        return v
    }
    func merit(_ base: [Double], _ c: Context) -> (Double, Vec) {
        let h = input(base,c), g = projection(h)
        let e = assess(h,g)
        var v = 0.0
        for i in 0..<n { v += g[i]*g[i]*Self.metric[i] }
        return (v / e.total, e.shift)
    }

    // Collapse fixed history into a constant term, leaving an inexpensive
    // differentiable 2D response for the inverse solver.
    func integrate(_ w: Double, _ c: Context, into combined: inout [Vec]) {
        for i in 0..<10 { combined[i] += w*weights[i] }
        if n == 12 {
            let m = lag.value(c) * scale
            let offset = weights[10]*m.x + weights[11]*m.y
            combined[0] += offset * (w/0.22)
        }
    }

    /// One recursive least-squares update and *pre-update* predictive score.
    mutating func train(_ base: [Double], _ c: Context, _ y: Vec, _ count: Int) -> Double {
        let h = input(base,c), g = projection(h), old = assess(h,g)
        let residual = y - old.shift
        let norm = 0.5*residual.starNorm2/old.total
        for i in 0..<n {
            let k = g[i] / old.total
            weights[i] += residual*k
            for j in 0..<n { p[i*n+j] -= k*g[j] }
        }
        if count >= 7 {
            noise2 *= 0.82 + 0.18*min(8,norm)
            noise2 = max(0.0001,min(0.0064,noise2))
        }
        // Heavy-tailed two-dimensional score downweights isolated sensor errors.
        return -log(old.total) - 4*log1p(norm/3)
    }
}

private struct ForecastBank {
    let lags: [Lag]
    private(set) var experts: [Expert]
    private(set) var mass: [Double]
    private(set) var count = 0
    init(_ lags: [Lag]) {
        self.lags = lags
        experts = lags.map(Expert.init)
        let initial = lags.map { $0 == .instant ? 4.0 : 1.0 }
        let total = initial.reduce(0,+)
        mass = initial.map { $0/total }
    }
    var uncertainty: Double {
        var v = 0.0
        for i in experts.indices { v += mass[i]*experts[i].coverageError2 }
        return sqrt(v)
    }

    func predict(_ a: Vec, _ c: Context) -> Estimate {
        let base = features(a)
        var mean = Vec.zero, second = 0.0, noise = 0.0
        for i in experts.indices {
            let e = experts[i].predict(base,c)
            mean += mass[i]*e.shift
            noise += mass[i]*e.noise2
            second += mass[i]*(e.epistemic2 + 0.5*e.shift.starNorm2)
        }
        // Law of total variance, averaged over the two axes.
        return Estimate(shift: mean, epistemic2: max(0,second-0.5*mean.starNorm2), noise2: noise)
    }

    func score(_ a: Vec, _ c: Context, _ goal: Vec?) -> Double {
        let base = features(a)
        var gain = 0.0, shift = Vec.zero
        for i in experts.indices {
            let (reduction, delta) = experts[i].merit(base,c)
            gain += mass[i]*reduction
            shift += mass[i]*delta
        }
        if let goal, count >= 3 { gain *= 1 + 0.35*tanh(goal.starLength-(goal-shift).starLength) }
        return gain
    }

    mutating func train(_ a: Vec, _ c: Context, _ y: Vec) {
        let base = features(a)
        var scores = [Double](), largest = -Double.infinity
        for i in experts.indices {
            let s = experts[i].train(base,c,y,count) + 0.965*log(max(mass[i],1e-6))
            scores.append(s)
            largest = max(largest,s)
        }
        let relative = scores.map { exp($0-largest) }
        let sum = relative.reduce(0,+)
        for i in mass.indices { mass[i] = relative[i]/sum }
        count += 1
    }

    func inverse(_ target: Vec, _ c: Context, allowed: (Vec)->Bool) -> Vec? {
        var w = [Vec](repeating: .zero, count: 10)
        for i in experts.indices { experts[i].integrate(mass[i],c,into:&w) }
        func forward(_ a: Vec) -> Vec {
            let h = features(a)
            var y = Vec.zero
            for i in h.indices { y += w[i]*h[i] }
            return y
        }
        let dx = Vec(0.0001,0), dy = Vec(0,0.0001)
        var best: Vec?, score = Double.infinity
        func consider(_ a: Vec) {
            let value = (forward(a)-target).starNorm2 + 0.00005*a.starNorm2
            if value < score, allowed(a) { best = a; score = value }
        }
        for start in [Vec.zero, target.starLimited(0.75), (-target).starLimited(0.75)] {
            var a = start
            for _ in 0..<8 {
                let residual = target-forward(a)
                if residual.starNorm2 < 1e-8 { break }
                let jx = (forward(a+dx)-forward(a-dx))*5000
                let jy = (forward(a+dy)-forward(a-dy))*5000
                let x = jx.starNorm2+0.003, z = jy.starNorm2+0.003, m = jx.starDot(jy)
                let b = residual.starDot(jx), d = residual.starDot(jy)
                let step = Vec(z*b-m*d, x*d-m*b)/(x*z-m*m)
                var advanced = false
                for factor in [1.0,0.5,0.25,0.125] {
                    let trial = (a + factor*step).starLimited()
                    if (target-forward(trial)).starNorm2 < residual.starNorm2 {
                        a = trial
                        advanced = true
                        break
                    }
                }
                if !advanced { break }
            }
            consider(a)
            if score < 0.00008 { break }
        }
        if best == nil {
            for k in 0..<32 {
                let theta = Double(k)*2.39996323
                consider(Vec(cos(theta),sin(theta))*sqrt((Double(k)+0.5)/32))
            }
        }
        return best
    }
}

struct TemporalMind {
    typealias Proposal = StarMind.Proposal
    typealias Intent = StarMind.Intent
    typealias Event = StarMind.Event
    enum Sampling { case active, random, maximin }
    private var ctx = Context()
    private var bank: ForecastBank
    private var rng: UInt64
    private var token: UInt64 = 0
    private var checking = false
    private var evidence = 0.0
    private let cumulative: Bool
    private var execution2 = 0.000144
    private var recent = [StarVector]()
    private let sampling: Sampling
    private let detect: Bool
    private(set) var pending: Proposal?
    private(set) var resets = 0
    var uncertainty: Double { bank.uncertainty }
    var learned: Int { bank.count }
    var distribution: [Lag:Double] { Dictionary(uniqueKeysWithValues: zip(bank.lags,bank.mass)) }
    var ready: Bool { !checking && learned >= 4 && uncertainty < 0.038 }

    init(seed: UInt64, only: Lag? = nil, sampling: Sampling = .active, detect: Bool = true, cumulative: Bool = true) {
        rng = seed
        bank = ForecastBank(only.map { [$0] } ?? Lag.allCases)
        self.sampling = sampling
        self.detect = detect
        self.cumulative = cumulative
    }

    private mutating func unit() -> Double {
        rng &+= 0x9e3779b97f4a7c15
        var v = rng
        v = (v ^ (v >> 30)) &* 0xbf58476d1ce4e5b9
        v = (v ^ (v >> 27)) &* 0x94d049bb133111eb
        return Double((v ^ (v >> 31)) >> 11) * 0x1p-53
    }

    func predict(_ command: StarVector) -> StarForecast? {
        guard command.starNorm2 <= 1.1025 else { return nil }
        let p = bank.predict(command,ctx)
        let jx = bank.predict(command + Vec(0.001,0),ctx).shift - p.shift
        let jy = bank.predict(command + Vec(0,0.001),ctx).shift - p.shift
        let propagated = execution2 * 500000 * (jx.starNorm2 + jy.starNorm2)
        return StarForecast(displacement: p.shift, epistemic: sqrt(p.epistemic2),
                            scatter: sqrt(p.noise2 + propagated))
    }

    func solve(_ desired: StarVector, allowed: (StarVector)->Bool = { _ in true }) -> StarVector? {
        guard desired.starNorm2 <= 64 else { return nil }
        return bank.inverse(desired,ctx,allowed:allowed)
    }

    private mutating func explore(_ goal: Vec?, _ allowed: (Vec)->Bool) -> Vec? {
        var pool = [(Vec,Double)]()
        for i in 0..<48 {
            let t = 2 * Double.pi * unit()
            let a = Vec(cos(t),sin(t))*sqrt(unit())
            var score: Double
            switch sampling {
            case .active: score = bank.score(a,ctx,goal)
            case .random: score = -Double(i)
            case .maximin:
                score = recent.isEmpty ? -Double(i) : Double.infinity
                for past in recent { score = min(score,(a-past).starNorm2) }
            }
            pool.append((a,score))
        }
        pool.sort { $0.1 > $1.1 }
        return pool.first(where: { allowed($0.0) })?.0
    }

    mutating func propose(desired: StarVector?, allowed: (StarVector)->Bool = { _ in true }) -> Proposal? {
        guard pending == nil, (desired?.starNorm2 ?? 0) <= 64 else { return nil }
        var intent: Intent = .probe
        var command: Vec?
        if checking {
            // The state has advanced since the anomaly. Verify against the
            // next conditional forecast, not the previous displacement.
            intent = .verify
            let candidate = ctx.last.starLimited(0.94)
            if allowed(candidate) { command = candidate }
        } else if let g = desired, learned >= 4, let a = solve(g,allowed:allowed) {
            let p = bank.predict(a,ctx)
            let local = p.epistemic2 <= 0.025*0.025 && (p.shift-g).starLength <= 0.05
            if ready || local {
                intent = .aim
                command = a
            }
        }
        if command == nil { command = explore(desired,allowed) }
        guard let action = command, let p = predict(action) else { return nil }
        token &+= 1
        let q = Proposal(id: token,intent:intent,command:action,forecast:p)
        pending = q
        return q
    }

    @discardableResult
    mutating func cancel(id: UInt64) -> Bool {
        guard pending?.id == id else { return false }
        pending = nil
        return true
    }

    @discardableResult
    mutating func observe(id: UInt64, actual: StarVector, before: StarVector, after: StarVector) -> Event {
        guard let request = pending, request.id == id else { return .stale }
        pending = nil
        let effect = after-before
        guard actual.starNorm2 <= 1.1025, effect.starNorm2 <= 16 else { return .invalid }
        let error2 = 0.5*(request.command-actual).starNorm2
        execution2 += (min(0.01,error2)-execution2) / Double(min(16,learned+3))
        let old = bank.predict(actual,ctx)
        let miss = (effect-old.shift).starLength
        let threshold = max(checking ? 0.13 : 0.16, sqrt(old.total)*(checking ? 3.8 : 4.8))
        var event: Event = checking ? .isolatedGlitch : .learned
        // A bounded, one-sided cumulative sum catches a series of medium
        // innovations. A single gross failure still needs a separate check.
        let z = miss / max(0.012,sqrt(old.total))
        if cumulative && learned >= 12 {
            evidence = max(0,evidence+min(z,6.5)-2.25)
        }
        let sustained = cumulative && learned >= 12 &&
            (checking ? z > 2.9 && miss > 0.042 : evidence >= 3.8)
        if detect && learned >= 8 && (miss > threshold || sustained) {
            if !checking {
                checking = true
                ctx.push(action:actual,effect:effect)
                return .suspect
            }
            // The first unusual reading could straddle the change boundary.
            // Use it only as history, never as a label in the replacement map.
            bank = ForecastBank(bank.lags)
            recent.removeAll(keepingCapacity:true)
            resets += 1
            event = .changed
        }
        if checking { evidence = 0 }
        checking = false
        bank.train(actual,ctx,effect)
        ctx.push(action:actual,effect:effect)
        if sampling == .maximin {
            if recent.count >= 64 { recent.removeFirst() }
            recent.append(actual)
        }
        return event
    }

    // Used only with an explicit simulated restart at rest or when evaluating
    // already trained weights. These do not change a coefficient or model mass.
    @discardableResult
    mutating func restartContext() -> Bool {
        guard pending == nil else { return false }
        ctx = Context()
        evidence = 0
        checking = false
        return true
    }

    @discardableResult
    mutating func advanceOnly(actual:StarVector, displacement:StarVector) -> Bool {
        guard pending == nil, actual.starNorm2 <= 1.1025, displacement.starNorm2 <= 16 else { return false }
        ctx.push(action:actual,effect:displacement)
        return true
    }
}
