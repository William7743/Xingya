import Foundation

/// Compact local preference learner over actual demonstrated greeting
/// parameters. State contains sufficient numeric statistics and bounded
/// demonstration IDs, not text, scripts, images or recordings.
struct GreetingPreference: Codable, Equatable {
    static let maxBias:Float=0.08
    static let halfLife:TimeInterval=21*86400
    private static let dimension=16
    private static let ridge=2.4
    private static let retain=0.985
    private static let maxRated=128
    private static let maxEvidence=68.0
    private var schema=1
    private var covariance=[Double](repeating:0,count:dimension*dimension)
    private var responses=[Double](repeating:0,count:dimension)
    private(set) var effectiveFeedback:Double=0
    private(set) var lastUpdate:TimeInterval=0
    private var rated=[UInt64]()
    var uniqueRecentRatings:Int {rated.count}
    var valid:Bool {stateValid()}

    init(){}
    mutating func reset(){self=GreetingPreference()}

    private static func features(_ p:GreetingParameters)->[Double]? {
        guard p.valid else{return nil}
        let f=p.features.map{Double($0)*2-1}
        let rate=Double(p.repetitions)/max(0.1,Double(p.waveDuration))
        let rhythm=max(-1,min(1,rate/1.25-1))
        // Intercept, 12 normalized generator values, measured wave-cycle rate,
        // and symmetric terms allow preference for moderate cadence/amplitude.
        return [1]+f+[rhythm,1-2*abs(rhythm),1-2*abs(f[3])]
    }
    private static func decay(_ elapsed:TimeInterval)->Double {
        exp(-log(2)*max(0,elapsed)/halfLife)
    }
    private func stateValid()->Bool {
        let n=Self.dimension
        guard schema==1,covariance.count==n*n,responses.count==n,
              effectiveFeedback.isFinite,effectiveFeedback>=0,effectiveFeedback<=Self.maxEvidence,
              lastUpdate.isFinite,lastUpdate>=0,lastUpdate<40_000_000_000,
              rated.count<=Self.maxRated,!rated.contains(0),Set(rated).count==rated.count,
              covariance.allSatisfy({$0.isFinite && abs($0)<=effectiveFeedback+0.001}),
              responses.allSatisfy({$0.isFinite && abs($0)<=effectiveFeedback+0.001}) else{return false}
        for i in 0..<n {
            if covariance[i*n+i]<(-0.000001){return false}
            for j in 0..<i {
                if abs(covariance[i*n+j]-covariance[j*n+i])>0.000001 {return false}
            }
        }
        guard abs(covariance[0]-effectiveFeedback)<0.0001 else{return false}
        return coefficients(at:lastUpdate) != nil
    }
    private static func solve(_ a:[Double],_ b:[Double])->[Double]? {
        let n=dimension
        var l=[Double](repeating:0,count:n*n)
        // Cholesky of bounded positive-definite normal equations.
        for i in 0..<n {
            for j in 0...i {
                var t=a[i*n+j]
                for k in 0..<j {t-=l[i*n+k]*l[j*n+k]}
                if i==j {
                    guard t.isFinite,t>0.00000001 else{return nil}
                    l[i*n+j]=sqrt(t)
                }else{l[i*n+j]=t/l[j*n+j]}
            }
        }
        var y=b
        for i in 0..<n {
            for j in 0..<i {y[i]-=l[i*n+j]*y[j]}
            y[i]/=l[i*n+i]
        }
        var x=y
        for i in stride(from:n-1,through:0,by:-1) {
            if i+1<n {for j in i+1..<n {x[i]-=l[j*n+i]*x[j]}}
            x[i]/=l[i*n+i]
        }
        return x.allSatisfy{$0.isFinite} ? x:nil
    }
    private func coefficients(at time:TimeInterval)->[Double]? {
        guard time.isFinite,time>=0 else{return nil}
        let n=Self.dimension
        let factor=Self.decay(time-lastUpdate)
        var a=covariance.map{$0*factor}
        for i in 0..<n {a[i*n+i]+=Self.ridge}
        return Self.solve(a,responses.map{$0*factor})
    }

    /// Call only when the caller associates an explicit rating with an
    /// actual physically validated demonstrated action, using its unique
    /// demonstration token and a consistent Unix-time clock.
    @discardableResult mutating func record(_ p:GreetingParameters,demonstrationID:UInt64,
        liked:Bool,physicalValid:Bool,physicalScore:Double,frames:Int,at time:TimeInterval)->Bool {
        guard physicalValid,physicalScore.isFinite,(0.74...1).contains(physicalScore),frames>=20,
              demonstrationID != 0,!rated.contains(demonstrationID),
              time.isFinite,time>=0,time<40_000_000_000,
              let x=Self.features(p),stateValid() else{return false}
        let factor=Self.retain*Self.decay(time-lastUpdate)
        let r:Double=liked ? 1:-1
        let n=Self.dimension
        for i in 0..<n {
            responses[i]=factor*responses[i]+r*x[i]
            for j in 0..<n {covariance[i*n+j]=factor*covariance[i*n+j]+x[i]*x[j]}
        }
        effectiveFeedback=factor*effectiveFeedback+1
        lastUpdate=max(lastUpdate,time)
        rated.append(demonstrationID)
        if rated.count>Self.maxRated {rated.removeFirst(rated.count-Self.maxRated)}
        return true
    }

    /// Immutable, cheap scoring snapshot, intended to be constructed once per
    /// candidate pool. Intercept absorbs overall approval but is omitted from
    /// ranking. A single explicit rating has limited influence.
    func scorer(at time:TimeInterval)->(GreetingParameters)->Float {
        guard stateValid(),let coefficients=coefficients(at:time) else{return {_ in 0}}
        let evidence=effectiveFeedback*Self.decay(time-lastUpdate)
        let support=Float(evidence/(evidence+3.0))
        return {p in
            guard let x=Self.features(p),support>0 else{return 0}
            var dot:Double=0
            for i in 1..<Self.dimension {dot+=coefficients[i]*x[i]}
            return Self.maxBias*support*Float(tanh(1.6*dot))
        }
    }

    /// Local numeric state only. The caller owns where/when it is stored.
    static func restore(_ data:Data?)->GreetingPreference {
        guard let data,data.count<=32768,
              let decoded=try? JSONDecoder().decode(Self.self,from:data),
              decoded.stateValid() else{return GreetingPreference()}
        return decoded
    }
}
