import Foundation

/// Numeric, session-only preference model for already certified duets.
/// The caller ties one explicit rating to one completed demonstration.
/// No generated curve, utterance, sensor sample or file reference is stored.
struct DuetTaste {
    private struct Rating {
        let x: [Float]
        let target: Float
    }
    private static let capacity = 32
    private static let width = 7
    // Typical centre and spread in the generator's feature coordinates.
    // Retain a nonzero scale even for tightly clustered movement features.
    private static let center: [Float] = [0.435,0.36,0.505,0.555,0.235,0.50,0.36]
    private static let spread: [Float] = [0.09,0.15,0.13,0.34,0.105,0.125,0.09]
    private static let initial: [Float] = {
        // Seven hidden units. Each has a bias followed by seven coefficients.
        // Units start aligned with the features but may rotate during fitting.
        // The scalar output uses a bias, seven linear and 28 quadratic terms.
        var w = [Float](repeating:0,count:92)
        for i in 0..<width { w[8*i+1+i]=1 }
        return w
    }()
    private var samples = [Rating]()
    private var w = DuetTaste.initial
    private var support: Float = 0
    private var contrast: Float = 0
    private var predictiveLift: Float = 0
    private var liftMass: Float = 0
    private var neutralRate: Float = 0.5
    #if TASTE_QA
    var ungated = false
    #endif
    private(set) var count = 0
    init() {}

    private static func normalize(_ x:[Float]) -> [Float]? {
        guard x.count == width else { return nil }
        var z = x
        for i in 0..<width {
            guard x[i].isFinite, x[i]>=0, x[i]<=1 else { return nil }
            z[i] = max(-2.8,min(2.8,(x[i]-center[i])/spread[i]))
        }
        return z
    }

    private static func sigmoid(_ x:Float) -> Float {
        1/(1+exp(-max(-16,min(16,x))))
    }

    private static func forward(_ z:[Float], _ w:[Float], _ h:inout [Float]) -> Float {
        var a=w[56]
        for i in 0..<width {
            let start=8*i
            var s=w[start]
            for k in 0..<width { s+=w[start+1+k]*z[k] }
            h[i]=tanh(s)
            a+=w[57+i]*h[i]
        }
        var slot=64
        for i in 0..<width {
            for j in i..<width {
                let basis = i==j ? h[i]*h[i]-0.35 : h[i]*h[j]
                a+=w[slot]*basis
                slot+=1
            }
        }
        return sigmoid(a)
    }

    /// A ranking signal, not an estimated probability of a real user's approval.
    /// Overall approval without contrasting examples carries little rank evidence.
    func score(_ features:[Float]) -> Float {
        guard count>0, let z=Self.normalize(features) else { return 0.5 }
        var h=[Float](repeating:0,count:Self.width)
        let p=Self.forward(z,w,&h), baseline=Self.sigmoid(w[56])
        let adjusted=baseline+contrast*(p-baseline)
        return max(0,min(1,0.5+support*(adjusted-0.5)))
    }

    @discardableResult
    mutating func rate(_ features:[Float], positive:Bool) -> Bool {
        guard let z=Self.normalize(features),count<Int.max else { return false }
        // Score *before* including this label. If features have not predicted
        // feedback better than a constant approval rate, shrink rank changes.
        let y: Float = positive ? 1 : 0
        if count>0 {
            var h=[Float](repeating:0,count:Self.width)
            let guess=0.5+support*(Self.forward(z,w,&h)-0.5)
            let improvement=(neutralRate-y)*(neutralRate-y)-(guess-y)*(guess-y)
            predictiveLift=0.90*predictiveLift+improvement
            liftMass=0.90*liftMass+1
        }
        if samples.count == Self.capacity { samples.removeFirst() }
        samples.append(Rating(x:z,target:y))
        count+=1
        // Refit from the same neutral prior on a small, recency-weighted replay
        // buffer. Replaying a sample does not make it an extra user observation.
        var mass=[Float](repeating:0,count:samples.count)
        var weight:Float=1,total:Float=0,positiveMass:Float=0
        for i in samples.indices.reversed() {
            mass[i]=weight
            total+=weight
            positiveMass+=samples[i].target*weight
            weight*=0.91
        }
        let share=positiveMass/total
        support=total/(total+1.75)
        neutralRate=(positiveMass+1)/(total+2)
        let warm=max(0,min(1,Float(20-samples.count)/12))
        let evidence=max(0.22,min(1,0.94+5*predictiveLift/max(1,liftMass)))
        let diversity=sqrt(max(0,4*share*(1-share)))
        let oneClass=min(1/(1+0.20*Float(samples.count-1)),exp(-0.40*Float(samples.count-7)))
        contrast=max(oneClass,diversity*(warm+(1-warm)*evidence))
        #if TASTE_QA
        if ungated {contrast=max(1/(1+0.20*Float(samples.count-1)),diversity)}
        #endif
        var model=Self.initial
        var h=Array(repeating:Float(0),count:Self.width)
        var back=h
        var gradient=Array(repeating:Float(0),count:model.count)
        for _ in 0..<14 {
            for k in gradient.indices { gradient[k]=0 }
            for n in samples.indices {
                let item=samples[n]
                let p=Self.forward(item.x,model,&h)
                let delta=(item.target-p)*mass[n]/total
                gradient[56]+=delta
                for i in 0..<Self.width {
                    gradient[57+i]+=delta*h[i]
                    back[i]=model[57+i]
                }
                // Differentiate every quadratic term, including both factors
                // on the diagonal, before changing any parameter.
                var slot=64
                for i in 0..<Self.width {
                    for j in i..<Self.width {
                        let basis=i==j ? h[i]*h[i]-0.35 : h[i]*h[j]
                        gradient[slot]+=delta*basis
                        back[i]+=model[slot]*h[j]
                        back[j]+=model[slot]*h[i]
                        slot+=1
                    }
                }
                for i in 0..<Self.width {
                    let d=delta*back[i]*(1-h[i]*h[i])
                    let start=8*i
                    gradient[start]+=d
                    for k in 0..<Self.width { gradient[start+1+k]+=d*item.x[k] }
                }
            }
            for k in model.indices {
                let rate: Float = k<56 ? 0.20 : (k<64 ? 0.88:0.65)
                let decay: Float = k<56 ? 0.14 : (k<64 ? 0.038:0.060)
                let step=gradient[k]-decay*(model[k]-Self.initial[k])
                model[k]=max(-4,min(4,model[k]+rate*step))
            }
        }
        w=model
        return true
    }

    #if TASTE_QA
    var weightMovement: (Float,Float) {
        var hidden:Float=0,out:Float=0
        for i in w.indices {
            let d=w[i]-Self.initial[i]
            if i<56 { hidden+=d*d } else { out+=d*d }
        }
        return (sqrt(hidden),sqrt(out))
    }
    var replayCount: Int { samples.count }
    #endif
}
