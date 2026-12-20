import Foundation

/// Functional two-compartment readout. Context and sensory terms are learned
/// separately, then interact within each of the 16 decision units.
/// The only mutable state is short-term feedback memory for this game.
struct DendriticRuleMind {
    private typealias W=RuleCoefficients
    private(set) var memory=[Float](repeating:0,count:8)
    struct Decision {
        let answer:Int
        let probabilities:[Float]
        let sensory:[Float]
        let apical:[Float]
        let integrated:[Float]
    }
    func decide(_ cue:Int,withoutContext:Bool=false)->Decision? {
        guard (0..<4).contains(cue) else{return nil}
        var s=[Float](),a=[Float](),z=[Float]()
        s.reserveCapacity(16);a.reserveCapacity(16);z.reserveCapacity(16)
        for i in 0..<16 {
            let drive=tanhf(W.sensory[16*cue+i])
            var input:Float=0
            if !withoutContext {
                for j in 0..<8 {input+=W.context[i*8+j]*memory[j]}
            }
            let gate=tanhf(input)
            s.append(drive);a.append(gate);z.append(drive*(1+gate))
        }
        var logits=W.bias,best=0
        for i in 0..<4 {
            for j in 0..<16 {logits[i]+=W.output[16*i+j]*z[j]}
            if logits[i]>logits[best] {best=i}
        }
        let raw=logits.map{expf($0-logits[best])},sum=raw.reduce(0,+)
        guard sum.isFinite,sum>0 else{return nil}
        return Decision(answer:best,probabilities:raw.map{$0/sum},sensory:s,apical:a,integrated:z)
    }
    /// Contrast the model's own scores for matching versus exchanging the
    /// two context-sensitive cues. It is a preference, not a confidence.
    var tilt:Float {
        guard let p=decide(0)?.probabilities,let q=decide(1)?.probabilities else{return 0}
        return min(1,max(-1,((p[1]-p[0])+(q[0]-q[1]))*0.5))
    }
    mutating func feedback(cue:Int,answer:Int,correct:Bool){
        guard (0..<4).contains(cue),(0..<4).contains(answer) else{return}
        let index=cue*4+answer
        let sign:Float=correct ? 1:-1
        func sigmoid(_ x:Float)->Float {1/(1+expf(-max(-50,min(50,x))))}
        var x=W.inputBias,y=W.recurrentBias
        for i in 0..<24 {
            x[i]+=W.input[i*16+index]*sign
            for j in 0..<8 {y[i]+=W.recurrent[i*8+j]*memory[j]}
        }
        for i in 0..<8 {
            let r=sigmoid(x[i]+y[i]),z=sigmoid(x[i+8]+y[i+8])
            let n=tanhf(x[i+16]+r*y[i+16])
            memory[i]=(1-z)*n+z*memory[i]
        }
    }
}
