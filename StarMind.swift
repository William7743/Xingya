import Foundation

typealias StarVector = SIMD2<Double>

extension SIMD2 where Scalar == Double {
    var starNorm2: Double { x*x + y*y }
    var starLength: Double { sqrt(starNorm2) }
    func starLimited(_ radius: Double = 1) -> Self {
        starNorm2 > radius*radius ? self * (radius / starLength) : self
    }
    func starDot(_ b: Self) -> Double { x*b.x + y*b.y }
}

/// Local generator, completely independent of scene selection, motor noise and target choice.
private struct GestureSampler {
    var seed: UInt64

    mutating func uniform() -> Double {
        seed &+= 0x9e3779b97f4a7c15
        var v = seed
        v = (v ^ (v >> 30)) &* 0xbf58476d1ce4e5b9
        v = (v ^ (v >> 27)) &* 0x94d049bb133111eb
        return Double((v ^ (v >> 31)) >> 11) * 0x1p-53
    }

    mutating func disk() -> StarVector {
        let a = 2 * Double.pi * uniform()
        return StarVector(cos(a), sin(a)) * sqrt(uniform())
    }
}

/// Per-axis standard deviations. radius90 is a nominal predictive radius under
/// independent isotropic Gaussian errors. Empirical coverage is tested separately.
struct StarForecast {
    let displacement: StarVector
    let epistemic: Double
    let scatter: Double
    var sigma: Double { hypot(epistemic, scatter) }
    var radius90: Double { 2.145966026 * sigma }
}

/// Bayesian linear readout of a compact polynomial network. The two output
/// channels share a feature covariance, with independent coefficients.
/// No desired position, simulator state or requested command enters update().
private struct EffectMap {
    private var mean: [StarVector]
    private var covariance: [Double]
    private let n: Int
    private(set) var count = 0
    private var scatter2 = 0.020 * 0.020

    init(affine: Bool) {
        n = affine ? 3 : 10
        mean = Array(repeating: .zero, count: n)
        covariance = Array(repeating: 0, count: n*n)
        for i in 0..<n { covariance[i*n+i] = 1 }
    }

    // Scale nonlinear features more conservatively than linear ones.
    private func hidden(_ u: StarVector) -> [Double] {
        let x = u.x, y = u.y
        if n == 3 { return [0.22, x, y] }
        return [0.22, x, y,
                0.12*(x*x-0.25), 0.16*x*y, 0.12*(y*y-0.25),
                0.10*x*(x*x-0.5), 0.13*y*(x*x-1/6.0),
                0.13*x*(y*y-1/6.0), 0.10*y*(y*y-0.5)]
    }

    private func mul(_ h: [Double]) -> [Double] {
        var v = [Double](repeating: 0, count: n)
        for i in 0..<n {
            var a = 0.0
            for j in 0..<n { a += covariance[i*n+j] * h[j] }
            v[i] = a
        }
        return v
    }
    private func dot(_ a: [Double], _ b: [Double]) -> Double {
        var s = 0.0
        for i in 0..<n { s += a[i]*b[i] }
        return s
    }
    private func evaluate(_ h: [Double]) -> StarVector {
        var out = StarVector.zero
        for i in 0..<n { out += mean[i] * h[i] }
        return out
    }
    func predict(_ u: StarVector) -> StarForecast {
        let h = hidden(u)
        return StarForecast(displacement: evaluate(h), epistemic: sqrt(max(0, dot(h, mul(h)))),
                            scatter: sqrt(scatter2))
    }

    mutating func update(action u: StarVector, displacement d: StarVector) {
        let h = hidden(u), v = mul(h)
        let variance = max(0, dot(h, v)), denom = scatter2 + variance
        let residual = d - evaluate(h)
        for i in 0..<n {
            let k = v[i] / denom
            mean[i] += k * residual
            for j in 0..<n { covariance[i*n+j] -= k * v[j] }
        }
        // A bounded innovation-based noise estimate, separate from posterior
        // uncertainty. Delay this adjustment until the map is identifiable.
        if count >= 4 {
            let estimate = 0.5 * residual.starNorm2 * scatter2 / denom
            scatter2 += 0.25 * (min(9*scatter2, estimate) - scatter2)
            scatter2 = min(0.075*0.075, max(0.009*0.009, scatter2))
        }
        count += 1
    }

    // Integration points only, never a sequence of commands. Rotationally
    // symmetric quadrature over the interior, with a little extra edge mass.
    private static let reference: [StarVector] = (0..<32).map { i in
        let a = (Double(i % 8) + 0.375 * Double(i/8)) * .pi / 4
        let r = [0.26, 0.56, 0.76, 0.96][i/8]
        return StarVector(cos(a), sin(a)) * r
    }

    var uncertainty: Double {
        var total = 0.0
        for a in Self.reference {
            let h = hidden(a)
            total += max(0, dot(h, mul(h)))
        }
        return sqrt(total / Double(Self.reference.count))
    }

    /// Expected reduction of integrated posterior variance, from the same
    /// rank-one update as update(). It depends on actions actually achieved.
    func experimentScore(desired: StarVector?) -> (StarVector) -> Double {
        let grid = Self.reference.map(hidden)
        let goal = count >= 3 ? desired : nil
        let distance = goal?.starLength ?? 0
        return { u in
            let h = hidden(u), v = mul(h)
            let denom = scatter2 + max(0, dot(h, v))
            var trace = 0.0
            for g in grid {
                let projection = dot(g, v)
                trace += projection*projection
            }
            // Prefer an equally informative probe that leaves the star
            // closer to its current target. No target is a training label.
            let miss = goal.map { ($0-evaluate(h)).starLength } ?? 0
            return trace / denom * (1 + 0.35*tanh(distance-miss))
        }
    }

    /// Invert only the learned prediction. Projected damped Gauss-Newton
    /// plus backtracking, bounded so even a singular map cannot loop forever.
    func aim(_ goal: StarVector, allowed: (StarVector) -> Bool) -> StarVector? {
        let dx = StarVector(0.0001, 0), dy = StarVector(0, 0.0001)
        var best: StarVector?, cost = Double.infinity
        func loss(_ u: StarVector) -> Double {
            let p = predict(u)
            return (goal - p.displacement).starNorm2 + 0.24*p.epistemic*p.epistemic + 0.00008*u.starNorm2
        }
        // Numerical seeds are internal hypotheses. No simulated action is executed.
        for seed in [StarVector.zero, goal.starLimited(0.8), (-goal).starLimited(0.8)] {
            var u = seed, score = loss(u)
            for _ in 0..<7 {
                let err = goal - evaluate(hidden(u))
                let jx = (evaluate(hidden(u+dx)) - evaluate(hidden(u-dx))) * 5000
                let jy = (evaluate(hidden(u+dy)) - evaluate(hidden(u-dy))) * 5000
                let a = jx.starNorm2 + 0.003, b = jx.starDot(jy), c = jy.starNorm2 + 0.003
                let m = jx.starDot(err), k = jy.starDot(err)
                let step = StarVector(c*m-b*k, a*k-b*m) / (a*c-b*b)
                if step.starNorm2 < 1e-9 { break }
                var accepted = false
                for scale in [1.0, 0.5, 0.25, 0.125] {
                    let trial = (u + step*scale).starLimited()
                    let trialCost = loss(trial)
                    if trialCost < score {
                        u = trial
                        score = trialCost
                        accepted = true
                        break
                    }
                }
                if !accepted { break }
            }
            if score < cost, allowed(u) { best = u; cost = score }
        }
        // If the optimum was vetoed, explicitly search feasible alternatives.
        if best == nil {
            for u in Self.reference where allowed(u) {
                let s = loss(u)
                if s < cost { best = u; cost = s }
            }
        }
        return best
    }
}

/// One proposal at a time. A new controller is scoped to one action frame
/// (hand, coordinate convention, scale). All coordinates are dimensionless.
struct StarMind {
    enum Sampling { case active, random, maximin }
    enum Intent: String { case probe, verify, aim }
    enum Event: String { case learned, suspect, isolatedGlitch, changed, invalid, stale }
    struct Proposal {
        let id: UInt64
        let intent: Intent
        let command: StarVector
        let forecast: StarForecast
    }
    private struct Reading {
        let action: StarVector
        let effect: StarVector
        let innovation: StarVector
    }

    private var map: EffectMap
    private var sampler: GestureSampler
    private let sampling: Sampling
    private let affine: Bool
    private let detectChanges: Bool
    private var history = [StarVector]()
    private var suspect: Reading?
    private var sequence: UInt64 = 0
    private var motor2 = 0.012 * 0.012
    private var motorSamples = 0
    private(set) var pending: Proposal?
    private(set) var resets = 0
    var learned: Int { map.count }
    var uncertainty: Double { map.uncertainty }
    var ready: Bool { suspect == nil && map.count >= 4 && uncertainty <= 0.038 }

    init(seed: UInt64, sampling: Sampling = .active, affine: Bool = false, detectChanges: Bool = true) {
        map = EffectMap(affine: affine)
        sampler = GestureSampler(seed: seed)
        self.sampling = sampling
        self.affine = affine
        self.detectChanges = detectChanges
    }

    /// Execution error is propagated through the learned local Jacobian.
    /// It is deliberately omitted from the update conditioned on actual motion.
    func predict(_ command: StarVector) -> StarForecast? {
        guard command.starNorm2 <= 1.1025 else { return nil }
        let p = map.predict(command)
        let dx = map.predict(command + StarVector(0.001,0)).displacement - p.displacement
        let dy = map.predict(command + StarVector(0,0.001)).displacement - p.displacement
        let slope2 = 500000*(dx.starNorm2 + dy.starNorm2)
        return StarForecast(displacement: p.displacement, epistemic: p.epistemic,
                            scatter: sqrt(p.scatter*p.scatter + motor2*slope2))
    }

    /// Read-only evaluation or preview. Does not alter the pending action or weights.
    func solve(_ desired: StarVector, allowed: (StarVector) -> Bool = { _ in true }) -> StarVector? {
        guard desired.starNorm2 <= 64 else { return nil }
        return map.aim(desired, allowed: allowed)
    }

    private mutating func experiment(desired: StarVector?, allowed: (StarVector) -> Bool) -> StarVector? {
        let candidates = (0..<48).map { _ in sampler.disk() }
        if sampling == .random { return candidates.first(where: allowed) }
        let score: (StarVector) -> Double
        if sampling == .active {
            score = map.experimentScore(desired: desired)
        } else {
            let prior = history
            score = { u in
                var nearest = Double.infinity
                for old in prior { nearest = min(nearest, (u-old).starNorm2) }
                return nearest
            }
        }
        let ranked = candidates.map { ($0, score($0)) }.sorted { $0.1 > $1.1 }
        return ranked.first(where: { allowed($0.0) })?.0
    }

    /// nil desired = one explicit exploration request. Passing a real goal
    /// lets posterior uncertainty decide between exploration and exploitation.
    mutating func propose(desired: StarVector?, allowed: (StarVector) -> Bool = { _ in true }) -> Proposal? {
        guard pending == nil, (desired?.starNorm2 ?? 0) <= 64 else { return nil }
        let intent: Intent
        let u: StarVector?
        if let s = suspect {
            // Repeat a nearby action to discriminate a lasting change from
            // one corrupted reading. No old or new map is trained yet.
            intent = .verify
            let trial = (s.action*0.94 + sampler.disk()*0.055).starLimited()
            u = allowed(trial) ? trial : experiment(desired: desired, allowed: allowed)
        } else if let desired, map.count >= 4,
                  let aimed = solve(desired, allowed: allowed),
                  ready || (map.predict(aimed).epistemic <= 0.025 &&
                            (map.predict(aimed).displacement - desired).starLength <= 0.05) {
            intent = .aim
            u = aimed
        } else {
            intent = .probe
            u = experiment(desired: desired, allowed: allowed)
        }
        guard let command = u else { return nil }
        sequence &+= 1
        guard let forecast = predict(command) else { return nil }
        let item = Proposal(id: sequence, intent: intent, command: command, forecast: forecast)
        pending = item
        return item
    }

    @discardableResult
    mutating func cancel(id: UInt64) -> Bool {
        guard pending?.id == id else { return false }
        pending = nil
        return true
    }

    private mutating func absorb(_ reading: Reading) {
        map.update(action: reading.action, displacement: reading.effect)
        if sampling == .maximin {
            if history.count >= 64 { history.removeFirst() }
            history.append(reading.action)
        }
    }

    /// Compare the old model at the *measured* gesture before any update.
    /// Poor motor execution must not be misclassified as a changed world.
    @discardableResult
    mutating func observe(id: UInt64, actual: StarVector, before: StarVector, after: StarVector) -> Event {
        guard let proposal = pending, proposal.id == id else { return .stale }
        pending = nil
        let displacement = after-before
        guard actual.starNorm2 <= 1.1025, displacement.starNorm2 <= 16 else { return .invalid }
        motorSamples = min(14, motorSamples+1)
        let executionError = 0.5*(actual-proposal.command).starNorm2
        motor2 += (min(0.01,executionError)-motor2) / Double(motorSamples+2)
        let old = map.predict(actual)
        let innovation = displacement - old.displacement
        let current = Reading(action: actual, effect: displacement, innovation: innovation)
        let limit = max(suspect == nil ? 0.155 : 0.11, (suspect == nil ? 4.6 : 3.6) * old.sigma + 0.026)
        if detectChanges && map.count >= 5 && innovation.starLength > limit {
            if let first = suspect,
               first.innovation.starDot(innovation) > 0.50*first.innovation.starLength*innovation.starLength {
                map = EffectMap(affine: affine)
                history.removeAll(keepingCapacity: true)
                resets += 1
                suspect = nil
                absorb(first)
                absorb(current)
                return .changed
            }
            suspect = current
            return .suspect
        }
        let wasChecking = suspect != nil
        suspect = nil
        absorb(current)
        return wasChecking ? .isolatedGlitch : .learned
    }
}
