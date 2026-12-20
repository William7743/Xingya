import Foundation

enum PlaySign:Int,CaseIterable {
    case rock=0,paper=1,scissors=2
    func name(english:Bool)->String {
        switch self {
        case .rock:return english ? "rock":"石头"
        case .paper:return english ? "paper":"布"
        case .scissors:return english ? "scissors":"剪刀"
        }
    }
    fileprivate func offset(by difference:Int)->PlaySign {
        PlaySign(rawValue:(rawValue+difference+3)%3)!
    }
    fileprivate func difference(from previous:PlaySign)->Int {
        (rawValue-previous.rawValue+3)%3
    }
}

/// Online, session-only opponent forecasting. A pre-reveal decision is
/// immutable, and the only observation entry is its matching reveal token.
final class PlayForecast {
    enum Mode {case neural,random,marginalFrequency,firstOrderFrequency,higherOrderFrequency,relativeFrequency,frozenReadout}
    enum Outcome:Int {case loss = -1,draw = 0,win = 1
        fileprivate func name(_ english:Bool)->String {
            switch self {
            case .win:return english ? "won":"赢了"
            case .draw:return english ? "tied":"平局"
            case .loss:return english ? "lost":"输了"
            }
        }
    }
    enum Basis:String,CaseIterable {
        case marginal,opponentLast,relativeOpponent,ourLast,relativeUs
        case outcomeRelative,secondOrder,relativeHistory,lagTwo,relativePair
        func name(english:Bool)->String {
            switch self {
            case .marginal:return english ? "overall sign frequency":"对方整体出拳倾向"
            case .opponentLast:return english ? "the opponent's last sign":"对方上一手"
            case .relativeOpponent:return english ? "changes from the opponent's previous sign":"对方两手之间的变化"
            case .ourLast:return english ? "my preceding sign":"我上一手"
            case .relativeUs:return english ? "responses relative to my last sign":"对方相对我上一手的变化"
            case .outcomeRelative:return english ? "the preceding win, draw or loss":"上一局胜负后的出拳变化"
            case .secondOrder:return english ? "the opponent's preceding two signs":"对方前两手"
            case .relativeHistory:return english ? "the recent pattern of changes":"最近两手的变化规律"
            case .lagTwo:return english ? "the opponent's sign two turns ago":"对方倒数第二手"
            case .relativePair:return english ? "the preceding outcome and change":"上一局胜负与手势变化"
            }
        }
        fileprivate var rows:Int {
            switch self {
            case .marginal,.relativeOpponent,.relativeUs,.lagTwo:return 1
            case .opponentLast,.ourLast,.outcomeRelative,.relativeHistory:return 3
            case .secondOrder,.relativePair:return 9
            }
        }
        fileprivate var prior:Double {
            switch self {
            case .marginal:return 1.15
            case .relativeOpponent:return 1.42
            case .relativeUs:return 1.28
            case .opponentLast:return 0.94
            case .ourLast:return 0.82
            case .outcomeRelative:return 1.02
            case .secondOrder:return 0.68
            case .relativeHistory:return 0.90
            case .lagTwo:return 0.92
            case .relativePair:return 0.66
            }
        }
    }
    struct Evidence:Equatable {
        let basis:Basis
        let observations:Int
        let weight:Double
        let probabilities:[Double]
        let context:[Int]
        var mostLikely:PlaySign {
            PlaySign(rawValue:PlayForecast.best(probabilities))!
        }
    }
    struct Decision:Equatable {
        let id:UUID
        let session:UUID
        let round:Int
        let attempt:Int
        let choice:PlaySign
        let predictedOpponent:PlaySign?
        let opponentProbabilities:[Double]
        let policyProbabilities:[Double]
        let expectedValues:[Double]
        let confidence:Double
        let exploration:Double
        let evidence:[Evidence]
        var expectedScore:Double {expectedValues[choice.rawValue]}
        var selectionProbability:Double {policyProbabilities[choice.rawValue]}
        func explanation(english:Bool)->String {
            let sign=choice.name(english:english)
            if let prediction=predictedOpponent {
                let next=prediction.name(english:english)
                let probability=Int((100*opponentProbabilities[prediction.rawValue]).rounded())
                let strongest=evidence.filter{$0.observations>0}.max {a,b in
                    a.weight*(a.probabilities.max()!-1.0/3)<b.weight*(b.probabilities.max()!-1.0/3)
                }
                let base=english ? "Before seeing your move, I estimated \(next) at \(probability)% and locked \(sign).":
                    "看到你这一手之前，我估计你出\(next)的可能性约\(probability)%，已经锁定\(sign)。"
                var pieces=[base]
                if let strongest {
                    let title=strongest.basis.name(english:english)
                    let c=strongest.context
                    var detail=""
                    if [.opponentLast,.relativeOpponent,.ourLast,.relativeUs,.lagTwo].contains(strongest.basis),let value=c.first,let g=PlaySign(rawValue:value) {
                        detail=english ? " (\(g.name(english:true)))":"（\(g.name(english:false))）"
                    }else if [.secondOrder,.relativeHistory].contains(strongest.basis),c.count>=2,
                             let a=PlaySign(rawValue:c[0]),let b=PlaySign(rawValue:c[1]){
                        detail=english ? " (\(a.name(english:true)) then \(b.name(english:true)))":"（\(a.name(english:false))→\(b.name(english:false))）"
                    }else if strongest.basis == .outcomeRelative,c.count>=2 {
                        let result=Outcome(rawValue:c[1])?.name(english) ?? ""
                        detail=english ? " (the opponent \(result) last round)":"（上局对方\(result)）"
                    }
                    pieces.append(english ? "The strongest trained cue was \(title)\(detail), with \(strongest.observations) earlier observations.":
                                  "本次最有影响的依据是\(title)\(detail)，对应\(strongest.observations)次已有观察。")
                }
                if choice.rawValue != PlayForecast.best(expectedValues) {
                    pieces.append(english ? "My randomized policy also explores less favored signs.":"这一次随机策略也给非最高估计收益的出法留了机会。")
                }
                return pieces.joined(separator:english ? " ":"")
            }
            return english ? "I didn't have a clear favorite before the reveal. I locked \(sign) using my randomized policy.":
                "揭晓之前我还没有明确的预测。我用带随机变化的策略锁定了\(sign)。"
        }
    }
    struct Statistics:Equatable {
        let rounds:Int
        let wins:Int
        let draws:Int
        let losses:Int
        let canceled:Int
        let predictions:Int
        let correctPredictions:Int
        let score:Int
        let meanLogLoss:Double
        let meanBrier:Double
        let meanExpectedScore:Double
    }
    struct RoundResult:Equatable {
        let decision:Decision
        let opponent:PlaySign
        let outcome:Outcome
        let predictionCorrect:Bool?
        let counterfactualScores:[Int]
        let bestResponse:PlaySign
        let logLoss:Double
        let statistics:Statistics
        func explanation(english:Bool)->String {
            let own=decision.choice.name(english:english),other=opponent.name(english:english)
            let alternative=bestResponse.name(english:english),result=outcome.name(english)
            var line=english ? "I locked \(own) before you revealed \(other). \(outcome == .draw ? "The round was a draw.":"I "+result+".")":
                "你揭晓\(other)之前，我已经锁定\(own)。\(outcome == .draw ? "这一局是平局。":"这局我"+result+"。")"
            if let correct=predictionCorrect,let predicted=decision.predictedOpponent {
                let guess=predicted.name(english:english)
                line += english ? " I predicted \(guess), which was \(correct ? "correct":"wrong").":
                    "我先前猜的是\(guess)，\(correct ? "猜中了。":"没猜中。")"
            }
            if bestResponse != decision.choice {
                line += english ? " Against that revealed sign, \(alternative) would have won.":"单看这一手实际出法，改出\(alternative)会赢。"
            }
            return line
        }
    }

    private struct PRNG {
        var state:UInt64
        mutating func unit()->Double {
            state &+= 0x9e3779b97f4a7c15
            var z=state;z=(z^(z>>30)) &* 0xbf58476d1ce4e5b9
            z=(z^(z>>27)) &* 0x94d049bb133111eb
            return Double((z^(z>>31))>>11)/9007199254740992
        }
    }
    private struct History {
        let own:PlaySign,opponent:PlaySign,outcome:Outcome
    }
    /// A categorical neuron with one three-way online readout. Weights
    /// always start at zero; the target coordinate is observed only in
    /// reveal(). Decaying support allows stale habits to lose influence.
    private struct Readout {
        var logits=SIMD3<Double>.zero
        var counts=SIMD3<Double>.zero
        var observations=0,lastRound=0
        func forgetting(_ round:Int)->Double {
            guard lastRound>0 else{return 1}
            return pow(0.94,Double(max(0,round-lastRound)))
        }
        func effective(_ round:Int)->Double {
            let c=counts*forgetting(round)
            return c.x+c.y+c.z
        }
        func distribution(_ round:Int,frequency:Bool,frozen:Bool)->SIMD3<Double> {
            if frozen {return SIMD3(repeating:1.0/3)}
            let decay=forgetting(round)
            var raw:SIMD3<Double>
            if frequency {
                let values=counts*decay+SIMD3(repeating:0.58)
                raw=values/(values.x+values.y+values.z)
            }else {
                raw=PlayForecast.softmax(logits*decay)
            }
            let support=effective(round)
            let retain=0.94*support/(support+0.48)
            return raw*retain+SIMD3(repeating:(1-retain)/3)
        }
        mutating func learn(_ label:Int,round:Int,neural:Bool) {
            let decay=forgetting(round)
            counts*=decay;logits*=decay
            if neural {
                let p=PlayForecast.softmax(logits)
                var y=SIMD3<Double>.zero;y[label]=1
                let n=counts.x+counts.y+counts.z
                let eta=n<1.8 ? 1.68:(n<5 ? 1.17:0.85)
                logits += eta*(y-p)
                for i in 0..<3 {logits[i]=max(-4.5,min(4.5,logits[i]))}
            }
            counts[label]+=1
            if observations<1_000_000 {observations+=1}
            lastRound=round
        }
    }
    private struct Expert {
        let basis:Basis
        var neurons:[Readout]
        var rating:Double=0
        init(_ basis:Basis){self.basis=basis;neurons=Array(repeating:Readout(),count:basis.rows)}
    }
    private struct Cue {
        let row:Int,anchor:PlaySign?,context:[Int]
        func rotate(_ p:SIMD3<Double>)->[Double] {
            guard let anchor else{return [p.x,p.y,p.z]}
            var result=[0.0,0,0]
            for j in 0..<3 {result[(anchor.rawValue+j)%3]=p[j]}
            return result
        }
        func label(_ target:PlaySign)->Int {anchor.map{target.difference(from:$0)} ?? target.rawValue}
    }
    private struct Proposal {
        let expert:Int,cue:Cue,probabilities:[Double],observations:Int
        let strength:Double
    }

    private let mutex=NSLock()
    private let mode:Mode
    private var rng:PRNG
    private var session=UUID()
    private var history=[History]()
    private var experts=Basis.allCases.map{Expert($0)}
    private var locked:Decision?
    private var lockedProposals=[Proposal]()
    private var attempt=0,rounds=0,wins=0,draws=0,losses=0,canceled=0,predictions=0,correct=0
    private var sumLogLoss=0.0,sumBrier=0.0,sumExpected=0.0
    private var predictiveRating=0.0
    init(seed:UInt64=UInt64.random(in:1...UInt64.max),mode:Mode = .neural){
        self.mode=mode;rng=PRNG(state:seed)
    }
    var pending:Decision? {mutex.lock();defer{mutex.unlock()};return locked}
    var statistics:Statistics {mutex.lock();defer{mutex.unlock()};return snapshot()}
    private func snapshot()->Statistics {
        let count=Double(max(1,rounds))
        return Statistics(rounds:rounds,wins:wins,draws:draws,losses:losses,canceled:canceled,predictions:predictions,
                          correctPredictions:correct,score:wins-losses,meanLogLoss:sumLogLoss/count,
                          meanBrier:sumBrier/count,meanExpectedScore:sumExpected/count)
    }
    func reset(seed:UInt64?=nil){
        mutex.lock();defer{mutex.unlock()}
        session=UUID();rng=PRNG(state:seed ?? UInt64.random(in:1...UInt64.max))
        history.removeAll();experts=Basis.allCases.map{Expert($0)}
        locked=nil;lockedProposals.removeAll()
        attempt=0;rounds=0;wins=0;draws=0;losses=0;canceled=0;predictions=0;correct=0
        sumLogLoss=0;sumBrier=0;sumExpected=0;predictiveRating=0
    }
    @discardableResult func cancel(_ id:UUID)->Bool {
        mutex.lock();defer{mutex.unlock()}
        guard locked?.id==id else{return false}
        locked=nil;lockedProposals.removeAll();canceled+=1
        return true
    }
    fileprivate static func best(_ p:[Double])->Int {
        var winner=0
        for i in 1..<p.count where p[i]>p[winner] {winner=i}
        return winner
    }
    private static func softmax(_ logits:SIMD3<Double>)->SIMD3<Double> {
        let maximum=max(logits.x,logits.y,logits.z)
        let p=SIMD3(exp(logits.x-maximum),exp(logits.y-maximum),exp(logits.z-maximum))
        return p/(p.x+p.y+p.z)
    }
    private static func payoff(_ own:PlaySign,_ opponent:PlaySign)->Int {
        switch own.difference(from:opponent) {case 0:return 0;case 1:return 1;default:return -1}
    }
    private func active(_ basis:Basis)->Bool {
        switch mode {
        case .random:return false
        case .marginalFrequency:return basis == .marginal
        case .firstOrderFrequency:return [.marginal,.opponentLast,.ourLast].contains(basis)
        case .higherOrderFrequency:return [.marginal,.opponentLast,.ourLast,.secondOrder].contains(basis)
        default:return true
        }
    }
    private var frequency:Bool {
        mode == .marginalFrequency || mode == .firstOrderFrequency || mode == .higherOrderFrequency || mode == .relativeFrequency
    }
    private func cue(_ basis:Basis)->Cue? {
        if basis == .marginal {return Cue(row:0,anchor:nil,context:[])}
        guard let last=history.last else{return nil}
        let opponent=last.opponent,own=last.own,opponentResult=1-last.outcome.rawValue
        switch basis {
        case .marginal:return nil
        case .opponentLast:return Cue(row:opponent.rawValue,anchor:nil,context:[opponent.rawValue])
        case .relativeOpponent:return Cue(row:0,anchor:opponent,context:[opponent.rawValue])
        case .ourLast:return Cue(row:own.rawValue,anchor:nil,context:[own.rawValue])
        case .relativeUs:return Cue(row:0,anchor:own,context:[own.rawValue])
        case .outcomeRelative:return Cue(row:opponentResult,anchor:opponent,context:[opponent.rawValue,opponentResult-1])
        default:
            guard history.count>=2 else{return nil}
            let older=history[history.count-2].opponent,difference=opponent.difference(from:older)
            switch basis {
            case .secondOrder:return Cue(row:older.rawValue*3+opponent.rawValue,anchor:nil,context:[older.rawValue,opponent.rawValue])
            case .relativeHistory:return Cue(row:difference,anchor:opponent,context:[older.rawValue,opponent.rawValue,difference])
            case .lagTwo:return Cue(row:0,anchor:older,context:[older.rawValue])
            case .relativePair:return Cue(row:opponentResult*3+difference,anchor:own,context:[own.rawValue,opponent.rawValue,opponentResult-1,difference])
            default:return nil
            }
        }
    }
    private func forecast()->([Double],[Evidence],[Proposal]){
        let round=rounds+1
        var proposals=[Proposal]()
        for (i,expert) in experts.enumerated() where active(expert.basis) {
            guard let c=cue(expert.basis) else{continue}
            let neuron=expert.neurons[c.row]
            let support=neuron.effective(round)
            let p=c.rotate(neuron.distribution(round,frequency:frequency,frozen:mode == .frozenReadout))
            // Weight only information that this context has learned, while
            // retaining all cold proposals for their honest next update.
            let familiarity=support/(support+0.75)
            let weight=expert.basis.prior*familiarity*exp(expert.rating)
            proposals.append(Proposal(expert:i,cue:c,probabilities:p,observations:neuron.observations,strength:weight))
        }
        let total=proposals.reduce(0){$0+$1.strength}
        guard total>0.000001 else{return ([1.0/3,1.0/3,1.0/3],[],proposals)}
        // If the aggregate has recently predicted worse than uniform,
        // shrink all constituents towards uniform. The multiplier is
        // learned prequentially on *earlier* revealed rounds, so cold
        // starts and new patterns do not assume a familiar opponent.
        // Display each used constituent, preserving exact mixture evidence.
        let trust=min(1,max(0.42,exp(0.42*predictiveRating)))
        var probability=[0.0,0,0],evidence=[Evidence]()
        for p in proposals where p.strength>0 {
            let w=p.strength/total
            let used=p.probabilities.map{trust*$0+(1-trust)/3}
            for i in 0..<3 {probability[i]+=w*used[i]}
            evidence.append(Evidence(basis:experts[p.expert].basis,observations:p.observations,
                                     weight:w,probabilities:used,context:p.cue.context))
        }
        let sum=probability.reduce(0,+)
        probability=probability.map{$0/sum}
        // The no-readout ablation is exactly the uniform control, even
        // when floating-point summation of uniform constituents differs
        // by a last bit. Its contextual counts still update in reveal.
        if mode == .frozenReadout {probability=[1.0/3,1.0/3,1.0/3]}
        return (probability,evidence.sorted{$0.weight>$1.weight},proposals)
    }
    func lock()->Decision {
        mutex.lock();defer{mutex.unlock()}
        if let current=locked{return current}
        let (p,evidence,proposals)=forecast()
        let expected=PlaySign.allCases.map{own in
            PlaySign.allCases.reduce(0.0){$0+Double(Self.payoff(own,$1))*p[$1.rawValue]}
        }
        let ordered=p.sorted(by:>)
        let contrast=max(0,ordered[0]-ordered[1])
        let prediction=contrast>=0.045 ? PlaySign(rawValue:Self.best(p)):nil
        // A move's expected score, not the top opponent class alone, drives
        // action. Always give every sign a nonzero exploration chance.
        let spread=expected.max()!-expected.min()!
        let engagement=1.35+0.30*(1-exp(-Double(rounds)/10))
        let leverage=min(0.88,max(0,engagement*spread))
        let exploration=1-leverage
        let soft=Self.softmax(SIMD3(expected[0],expected[1],expected[2])/0.085)
        let policy=(0..<3).map{exploration/3+leverage*soft[$0]}
        let draw=rng.unit()
        let choice:PlaySign=draw<policy[0] ? .rock:(draw<policy[0]+policy[1] ? .paper:.scissors)
        attempt+=1
        let decision=Decision(id:UUID(),session:session,round:rounds+1,attempt:attempt,choice:choice,
                              predictedOpponent:prediction,opponentProbabilities:p,policyProbabilities:policy,
                              expectedValues:expected,confidence:contrast,exploration:exploration,evidence:evidence)
        locked=decision;lockedProposals=proposals
        return decision
    }
    @discardableResult func reveal(_ opponent:PlaySign,for id:UUID)->RoundResult? {
        mutex.lock();defer{mutex.unlock()}
        guard let decision=locked,decision.id==id,decision.session==session,decision.round==rounds+1 else{return nil}
        locked=nil
        let proposals=lockedProposals;lockedProposals.removeAll()
        rounds+=1
        let result=Outcome(rawValue:Self.payoff(decision.choice,opponent))!
        switch result {case .win:wins+=1;case .draw:draws+=1;case .loss:losses+=1}
        let forecastCorrect=decision.predictedOpponent.map{$0==opponent}
        if let forecastCorrect {predictions+=1;if forecastCorrect {correct+=1}}
        let logLoss = -log(max(1e-8,decision.opponentProbabilities[opponent.rawValue]))
        sumLogLoss+=logLoss
        // Zero denotes performance equal to a uniform prediction.
        predictiveRating=max(-2.5,min(1.5,0.78*predictiveRating+log(3)-logLoss))
        for i in 0..<3 {
            let error=decision.opponentProbabilities[i]-(i==opponent.rawValue ? 1:0)
            sumBrier+=error*error
        }
        sumExpected+=decision.expectedScore
        // The delayed opponent observation adaptively scores pre-reveal
        // distributions, and only then updates the relevant readouts.
        for i in experts.indices {experts[i].rating*=0.84}
        for p in proposals {
            let observed=p.probabilities[opponent.rawValue]
            let reward=log(max(0.025,observed)*3)
            experts[p.expert].rating=max(-3,min(3,experts[p.expert].rating+0.72*reward))
            let label=p.cue.label(opponent)
            experts[p.expert].neurons[p.cue.row].learn(label,round:rounds,
                neural:mode == .neural)
        }
        history.append(History(own:decision.choice,opponent:opponent,outcome:result))
        if history.count>4 {history.removeFirst(history.count-4)}
        let actual=PlaySign.allCases.map{Self.payoff($0,opponent)}
        return RoundResult(decision:decision,opponent:opponent,outcome:result,predictionCorrect:forecastCorrect,
                           counterfactualScores:actual,bestResponse:opponent.offset(by:1),logLoss:logLoss,statistics:snapshot())
    }
    #if PLAY_QA
    var weightEnergy:Double {
        mutex.lock();defer{mutex.unlock()}
        return experts.reduce(0.0){sum,e in sum+e.neurons.reduce(0.0){n,w in n+w.logits.x*w.logits.x+w.logits.y*w.logits.y+w.logits.z*w.logits.z}}
    }
    #endif
}
