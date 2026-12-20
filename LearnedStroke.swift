import Foundation
import simd

/// A single learned, ordered stroke in a [0,1] × [0,1] board (y points up).
/// Geometric phase describes arc length, not the user's original timing.
/// AirPen supplies the physical time law after the trajectory is generated.
struct LearnedStroke: Codable {
    private static let schema = 1
    private static let sampleCount = 161
    private static let basisCount = 32
    private static let damping = 32.0
    private static let maximumRMS: Float = 0.035
    private let version: Int
    private let start: SIMD2<Float>
    private let goal: SIMD2<Float>
    private let weights: [SIMD2<Float>]
    let rms: Float

    var unitCount: Int { weights.count }
    var isValid: Bool { validatedPath() != nil }
    var path: [SIMD2<Float>] { validatedPath() ?? [] }

    private init(start: SIMD2<Float>, goal: SIMD2<Float>, weights: [SIMD2<Float>], rms: Float) {
        version = Self.schema
        self.start = start
        self.goal = goal
        self.weights = weights
        self.rms = rms
    }

    private enum CodingKeys: String, CodingKey { case version, start, goal, weights, rms }

    // Limit arrays from disk before allocation. Structural and geometric
    // validation are also repeated by isValid/path for any decoded model.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        start = try c.decode(SIMD2<Float>.self, forKey: .start)
        goal = try c.decode(SIMD2<Float>.self, forKey: .goal)
        rms = try c.decode(Float.self, forKey: .rms)
        var source = try c.nestedUnkeyedContainer(forKey: .weights)
        var values: [SIMD2<Float>] = []
        values.reserveCapacity(Self.basisCount)
        for _ in 0..<Self.basisCount {
            guard !source.isAtEnd else {
                throw DecodingError.dataCorruptedError(forKey: .weights, in: c, debugDescription: "Missing basis weights")
            }
            values.append(try source.decode(SIMD2<Float>.self))
        }
        guard source.isAtEnd else {
            throw DecodingError.dataCorruptedError(forKey: .weights, in: c, debugDescription: "Too many basis weights")
        }
        weights = values
        guard isValid else {
            throw DecodingError.dataCorruptedError(forKey: .weights, in: c, debugDescription: "Invalid stroke model")
        }
    }

    static func fit(_ points: [SIMD2<Float>]) -> LearnedStroke? {
        guard let source = clean(points) else { return nil }
        let times = design.progress
        let target = resample(source, at: times)
        let smoothSource = resample(source, at: (0..<sampleCount).map { Double($0) / Double(sampleCount-1) })
        // A light symmetric spatial filter after arc-length equalisation.
        // Endpoints remain the actual observed endpoints.
        var smooth = smoothSource
        for i in 1..<(smooth.count-1) {
            smooth[i] = smoothSource[i]*0.72 + (smoothSource[i-1]+smoothSource[i+1])*0.14
        }
        let filtered = times.map { u -> SIMD2<Float> in
            let q = u*Double(sampleCount-1), i = min(sampleCount-2, Int(q))
            return smooth[i] + (smooth[i+1]-smooth[i])*Float(q-Double(i))
        }
        let a = source[0], b = source[source.count-1]
        var rhs = Array(repeating: SIMD2<Double>.zero, count: basisCount)
        for i in 0..<sampleCount {
            let base = a+(b-a)*Float(times[i])
            let residual = filtered[i]-base
            let y = SIMD2<Double>(Double(residual.x), Double(residual.y))
            for j in 0..<basisCount { rhs[j] += design.response[i*basisCount+j]*y }
        }
        let fitted = design.constrainedSolve(rhs)
        let w = fitted.map { SIMD2<Float>(Float($0.x),Float($0.y)) }
        let trial = LearnedStroke(start: a, goal: b, weights: w, rms: 0)
        guard let generated = trial.validatedPath() else { return nil }
        let error = sqrt(zip(generated,target).reduce(Float(0)) { $0+simd_length_squared($1.0-$1.1) } / Float(sampleCount))
        let original = geometry(target), reconstructed = geometry(generated)
        guard error.isFinite, error <= min(maximumRMS,max(0.006,original.span*0.06)),
              abs(original.length-reconstructed.length) <= max(0.018,original.length*0.16),
              simd_length(original.extent-reconstructed.extent) <= max(0.018,original.span*0.10) else { return nil }
        return LearnedStroke(start: a, goal: b, weights: w, rms: error)
    }

    /// Timestamps/explicit hand loss must be validated before invoking fit.
    /// A positional discontinuity can be rejected here, but an invisible short
    /// gap cannot be inferred reliably from positions alone.
    private static func clean(_ points: [SIMD2<Float>]) -> [SIMD2<Float>]? {
        guard (8...2048).contains(points.count), points.allSatisfy(inBoard) else { return nil }
        var result: [SIMD2<Float>] = [points[0]]
        var steps: [Float] = []
        for p in points.dropFirst() {
            let step = simd_length(p-result.last!)
            if step <= 0.0001 { continue }
            guard step <= 0.20 else { return nil }
            result.append(p); steps.append(step)
        }
        guard result.count >= 8 else { return nil }
        let sorted = steps.sorted(), median = sorted[sorted.count/2]
        guard (steps.max() ?? 1) <= max(0.090,6.0*median) else { return nil }
        let g = geometry(result)
        guard g.span >= 0.055, g.length >= 0.07, g.length <= 4.5,
              g.length <= 9*g.span else { return nil }
        return result
    }

    private static func resample(_ source: [SIMD2<Float>], at phases: [Double]) -> [SIMD2<Float>] {
        var distances: [Double] = [0]
        distances.reserveCapacity(source.count)
        for i in 1..<source.count {
            distances.append(distances[i-1]+Double(simd_length(source[i]-source[i-1])))
        }
        let total = distances.last!
        var edge = 1
        return phases.map { phase in
            if phase <= 0 { return source[0] }
            if phase >= 1 { return source[source.count-1] }
            let s = phase*total
            while edge < source.count-1 && distances[edge] < s { edge += 1 }
            let dx = distances[edge]-distances[edge-1]
            let u = Float((s-distances[edge-1])/max(dx,1e-9))
            return source[edge-1]+(source[edge]-source[edge-1])*u
        }
    }

    private static func inBoard(_ p: SIMD2<Float>) -> Bool {
        p.x.isFinite && p.y.isFinite && (0...1).contains(p.x) && (0...1).contains(p.y)
    }

    private static func geometry(_ points: [SIMD2<Float>]) -> (extent: SIMD2<Float>, span: Float, length: Float) {
        var low = points[0], high = points[0], length: Float = 0
        for i in 1..<points.count {
            low = simd_min(low,points[i]); high = simd_max(high,points[i])
            length += simd_length(points[i]-points[i-1])
        }
        let extent = high-low
        return (extent,simd_length(extent),length)
    }

    private func validatedPath() -> [SIMD2<Float>]? {
        guard version == Self.schema, weights.count == Self.basisCount,
              Self.inBoard(start),Self.inBoard(goal),rms.isFinite,(0...Self.maximumRMS).contains(rms),
              weights.allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0.x)<=8 && abs($0.y)<=8 }) else { return nil }
        let d = Self.design, k = Self.basisCount
        let w = weights.map { SIMD2<Double>(Double($0.x),Double($0.y)) }
        var terminal = SIMD2<Double>.zero, terminalVelocity = SIMD2<Double>.zero
        for j in 0..<k {
            terminal += d.response[(Self.sampleCount-1)*k+j]*w[j]
            terminalVelocity += d.finalVelocity[j]*w[j]
        }
        // Learned force has decayed to zero, and the residual state must have
        // settled. In particular, start==goal is perfectly well-defined.
        guard simd_length(terminal) <= 0.00015, simd_length(terminalVelocity) <= 0.003 else { return nil }
        var points: [SIMD2<Float>] = []
        points.reserveCapacity(Self.sampleCount)
        for i in 0..<Self.sampleCount {
            var residual = SIMD2<Double>.zero
            for j in 0..<k { residual += d.response[i*k+j]*w[j] }
            let p = start+(goal-start)*Float(d.progress[i])+SIMD2(Float(residual.x),Float(residual.y))
            guard p.x.isFinite,p.y.isFinite,(-0.015...1.015).contains(p.x),(-0.015...1.015).contains(p.y) else { return nil }
            let q = simd_clamp(p,.zero,SIMD2(repeating:1))
            if let last = points.last, simd_length(q-last)>0.10 { return nil }
            points.append(q)
        }
        points[0] = start;points[points.count-1] = goal
        let g = Self.geometry(points)
        guard g.span >= 0.045, g.length >= 0.06, g.length <= 4.55, g.length <= 9.1*g.span else { return nil }
        return points
    }

    /// Linear response of a critically damped transformation system relative
    /// to a known rest-to-rest line: r'' + 2λr' + λ²r = λ² f(phase).
    /// f is a normalized Gaussian expansion gated by 4u(1-u). Its vanishing
    /// final force restores the point attractor, even for a closed stroke.
    /// Fit directly against positions using its linear responses to each basis;
    /// no differentiation of noisy demonstrations is necessary.
    private static let design = Design()
    private struct Design {
        let progress: [Double]
        let response: [Double]
        let finalVelocity: [Double]
        let lower: [Double]
        let constraint0: [Double]
        let constraint1: [Double]
        let inverse0: [Double]
        let inverse1: [Double]
        let cc00: Double, cc01: Double, cc11: Double

        init() {
            let n = LearnedStroke.sampleCount, k = LearnedStroke.basisCount
            let lambda = LearnedStroke.damping, h = 1/Double(n-1), decay = exp(-lambda*h)
            progress = (0..<n).map { i in
                let t = Double(i)/Double(n-1)
                return t*t*t*(10+t*(-15+6*t))
            }
            let width = 0.72/Double(k-1)
            var positions = Array(repeating: 0.0,count:k), velocities = positions
            var matrix = Array(repeating: 0.0,count:n*k)
            for i in 1..<n {
                let u = (Double(i)-0.5)*h
                let gauss = (0..<k).map { j in
                    let delta = (u-Double(j)/Double(k-1))/width
                    return exp(-0.5*delta*delta)
                }
                let gate = 4*u*(1-u)/gauss.reduce(0,+)
                for j in 0..<k {
                    let force = gate*gauss[j], offset = positions[j]-force
                    let slope = velocities[j]+lambda*offset
                    positions[j] = force+(offset+slope*h)*decay
                    velocities[j] = (velocities[j]-slope*lambda*h)*decay
                    matrix[i*k+j] = positions[j]
                }
            }
            response = matrix; finalVelocity = velocities
            let c0 = positions, c1 = velocities.map { $0/lambda }
            constraint0 = c0; constraint1 = c1
            var gram = Array(repeating:0.0,count:k*k)
            for i in 0..<k {
                for j in 0...i {
                    var a: Double = i==j ? 0.00008:0
                    for row in 0..<n { a += matrix[row*k+i]*matrix[row*k+j] }
                    gram[i*k+j] = a;gram[j*k+i] = a
                }
            }
            var factor = Array(repeating:0.0,count:k*k)
            for i in 0..<k {
                for j in 0...i {
                    var a = gram[i*k+j]
                    for t in 0..<j { a -= factor[i*k+t]*factor[j*k+t] }
                    factor[i*k+j] = i==j ? sqrt(max(a,1e-12)):a/factor[j*k+j]
                }
            }
            lower = factor
            let u0 = Self.solve(c0.map { SIMD2<Double>($0,0) },lower:factor).map(\.x)
            let u1 = Self.solve(c1.map { SIMD2<Double>($0,0) },lower:factor).map(\.x)
            inverse0 = u0; inverse1 = u1
            cc00 = zip(c0,u0).reduce(0){ $0+$1.0*$1.1 }
            cc01 = zip(c0,u1).reduce(0){ $0+$1.0*$1.1 }
            cc11 = zip(c1,u1).reduce(0){ $0+$1.0*$1.1 }
        }
        func constrainedSolve(_ rhs: [SIMD2<Double>]) -> [SIMD2<Double>] {
            var w = Self.solve(rhs,lower:lower)
            let v0 = zip(constraint0,w).reduce(SIMD2<Double>.zero){ $0+$1.0*$1.1 }
            let v1 = zip(constraint1,w).reduce(SIMD2<Double>.zero){ $0+$1.0*$1.1 }
            let determinant = cc00*cc11-cc01*cc01
            let nu0 = (v0*cc11-v1*cc01)/determinant
            let nu1 = (v1*cc00-v0*cc01)/determinant
            for i in w.indices { w[i] -= inverse0[i]*nu0+inverse1[i]*nu1 }
            return w
        }
        private static func solve(_ b: [SIMD2<Double>], lower: [Double]) -> [SIMD2<Double>] {
            let k = b.count
            var values = b
            for i in 0..<k {
                var q = values[i]
                for j in 0..<i { q -= lower[i*k+j]*values[j] }
                values[i] = q/lower[i*k+i]
            }
            for i in (0..<k).reversed() {
                var q = values[i]
                for j in (i+1)..<k { q -= lower[j*k+i]*values[j] }
                values[i] = q/lower[i*k+i]
            }
            return values
        }
    }
}

// Both primitives have the same phase clock, width and linear attractor.
// Interpolate the actual forcing weights and boundary conditions, regenerate
// the trajectory and measure consistency before accepting the new primitive.
extension LearnedStroke {
    func interpolated(with other:LearnedStroke,part:Float)->LearnedStroke? {
        guard (0.28...0.72).contains(part),let p=validatedPath(),let q=other.validatedPath(),p.count==q.count else{return nil}
        func mix(_ a:SIMD2<Float>,_ b:SIMD2<Float>)->SIMD2<Float>{a+(b-a)*part}
        let initial=mix(start,other.start),end=mix(goal,other.goal)
        var learned=[SIMD2<Float>]()
        for k in weights.indices {learned.append(mix(weights[k],other.weights[k]))}
        let trial=LearnedStroke(start:initial,goal:end,weights:learned,rms:0)
        guard let generated=trial.validatedPath() else{return nil}
        var total:Float=0
        for i in p.indices {total+=simd_distance_squared(generated[i],mix(p[i],q[i]))}
        let error=sqrt(total/Float(p.count))
        guard error.isFinite,error<0.0075 else{return nil}
        return LearnedStroke(start:initial,goal:end,weights:learned,rms:error)
    }
}
