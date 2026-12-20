import Foundation
import simd

/// A local error-correction layer for the first motor command. It learns
/// only from angles that were actually used and the endpoint that resulted.
/// No reference curve or requested ideal location is used as a training label.
struct ArmReflex:Codable {
    struct Observation {
        let point:V
        let angles:SIMD4<Float>
    }
    private static let centers:[V]={
        var p=[V]()
        for i in -2...2 {for j in -2...2 {for k in -2...2 {
            p.append(V(Float(i),Float(j),Float(k))*0.50)
        }}}
        return p
    }()
    private(set) var updates=0
    private var weights=[SIMD4<Float>](repeating:.zero,count:125)
    private var coverage=[Float](repeating:0,count:8)
    private var difficulty=[Float](repeating:0,count:8)
    var isValid:Bool {
        guard (0...5000000).contains(updates),weights.count==125,coverage.count==8,difficulty.count==8 else{return false}
        guard coverage.allSatisfy({(0...5000000).contains($0) && $0.rounded()==$0}),
              difficulty.allSatisfy({(0...2).contains($0)}),coverage.reduce(0,+)==Float(updates) else{return false}
        return weights.allSatisfy{q in (0..<4).allSatisfy{q[$0].isFinite && abs(q[$0])<=0.35001}}
    }
    static func sector(_ v:V)->Int {(v.x<0 ? 0:1)+(v.y<0 ? 0:2)+(v.z<0 ? 0:4)}
    private static func response(_ n:V,_ i:Int)->Float {
        let d=simd_length_squared(n-centers[i])
        return d>1.25 ? 0:exp(-4.7*d)
    }
    private func guess(_ n:V)->SIMD4<Float>{
        var y=SIMD4<Float>.zero
        for i in weights.indices {y+=weights[i]*Self.response(n,i)}
        return y
    }

    /// Use the learned body model to arbitrate between the base inverse
    /// network and its recent local correction, including out-of-region trials.
    func feedforward(_ target:V,map:LearnedArmMap)->SIMD4<Float>{
        let q=map.seed(target)
        guard updates>0 else{return q}
        let n=map.workspace.normalized(target)
        let other=simd_clamp(q+guess(n),SIMD4(repeating:-1),SIMD4(repeating:1))
        return simd_length_squared(map.forward(other)-target)<simd_length_squared(map.forward(q)-target) ? other:q
    }
    func solve(_ target:V,map:LearnedArmMap,last:Observation?=nil)->LearnedArmMap.Result? {
        guard map.workspace.contains(target) else{return nil}
        if let prior=last {
            // Feed forward the estimated *change* of pose, preserving the
            // previous elbow solution rather than jumping between branches.
            var angle=prior.angles
            // Evaluate the derivative on one branch. Subtracting the two
            // independent winners can change the elbow solution abruptly even
            // if two nearby endpoints are both reached with sub-mm error.
            let base=map.seed(prior.point)
            var predicted=map.seed(target)-base
            if updates>0 {
                let old=guess(map.workspace.normalized(prior.point))
                let refined=simd_clamp(base+old,SIMD4(repeating:-1),SIMD4(repeating:1))
                if simd_length_squared(map.forward(refined)-prior.point)<simd_length_squared(map.forward(base)-prior.point) {
                    predicted+=guess(map.workspace.normalized(target))-old
                }
            }
            let span=simd_length(target-prior.point)
            let maximum=min(0.085,span*6+0.0003)
            if simd_length(predicted*LearnedArmRig.halfRange)<=maximum {
                let q=simd_clamp(angle+predicted,SIMD4(repeating:-1),SIMD4(repeating:1))
                if simd_length_squared(map.forward(q)-target)<simd_length_squared(map.forward(angle)-target) {angle=q}
            }
            return map.inverse(target,starting:angle)
        }
        if updates>0,let solved=map.inverse(target,starting:feedforward(target,map:map)),solved.error<=0.0008 {
            return solved
        }
        return map.inverse(target)
    }
    @discardableResult mutating func remember(_ events:[Observation],map:LearnedArmMap)->Int {
        var last:V?
        let prior=updates
        for e in events {
            let n=map.workspace.normalized(e.point),a=e.angles
            guard (0..<3).allSatisfy({n[$0].isFinite && abs(n[$0])<1.05}),
                  (0..<4).allSatisfy({a[$0].isFinite && abs(a[$0])<=1.0001}),
                  simd_length(map.forward(a)-e.point)<0.003 else{continue}
            if let l=last,simd_length(n-l)<0.13 {continue}
            if updates>=5000000 || updates-prior>=100 {break}
            last=n
            let sector=Self.sector(n)
            let base=map.seed(e.point)
            let err=simd_length(map.forward(feedforward(e.point,map:map))-e.point)
            let rate:Float=coverage[sector]==0 ? 1:0.20
            difficulty[sector]+=rate*(err-difficulty[sector])
            coverage[sector]+=1
            let diff=a-base-guess(n)
            var denominator:Float=0.035
            for i in weights.indices {let h=Self.response(n,i);denominator+=h*h}
            let step=diff*(0.52/denominator)
            for i in weights.indices {
                let change=step*Self.response(n,i)
                weights[i]=simd_clamp(weights[i]+change,SIMD4(repeating:-0.35),SIMD4(repeating:0.35))
            }
            updates+=1
        }
        return updates-prior
    }
    func curiosity(_ n:V)->Float {
        let s=Self.sector(n)
        return 0.62/sqrt(1+coverage[s]*0.2)+0.38*min(1,difficulty[s]/0.035)
    }
}
