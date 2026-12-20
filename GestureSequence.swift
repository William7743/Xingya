import Foundation
import simd

/// A local, session-only sequence learner for already classified Vision
/// hand observations. No image, identity, command, or persistence interface.
final class GestureSequence {
    enum Mode {case temporal,firstOrder,frozenReadout,frequency}
    private let mode:Mode
    init(mode:Mode = .temporal){self.mode=mode}

    struct Guess:Equatable {
        let gesture:VisionHandGesture
        let context:[VisionHandGesture]
        let examples:Int
        let agreements:Int
        let neuralScore:Double
        let evidence:Double
        let checks:Int
        let correctChecks:Int
        let stamp:Double
    }
    struct Outcome:Equatable {
        let guess:Guess
        let observed:VisionHandGesture
        let stamp:Double
        var correct:Bool {guess.gesture==observed}
    }
    struct Event:Equatable {
        let gesture:VisionHandGesture
        let stamp:Double
        let confidence:Double
        let observations:Int
        let sequenceLength:Int
        let resolved:Outcome?
        let newGuess:Guess?
    }
    struct Snapshot:Equatable {
        let enabled:Bool
        let recent:[VisionHandGesture]
        let guess:Guess?
        let lastResult:Outcome?
        let correct:Int
        let guessed:Int
        let trainedTransitions:Int
        let checkedContexts:Int
        let correctContexts:Int
        var uncertain:Bool {guess==nil}
        func recap(english:Bool)->String {
            guard enabled else{return english ? "Gesture memory is off.":"手势序列记忆还未开启。"}
            guard !recent.isEmpty else{return english ? "I haven't confirmed a recent gesture yet.":"我还没有确认到最近的手势。"}
            let names=recent.suffix(8).map{GestureSequence.name($0,english:english)}
            let prefix=recent.count>8 ? "… → ":""
            return (english ? "The recent sequence I confirmed: ":"我刚刚确认的顺序是：")+prefix+names.joined(separator:" → ")+(english ? ".":"。")
        }
        func explanation(english:Bool)->String {
            guard enabled else{return english ? "Gesture memory is off.":"手势序列记忆还未开启。"}
            var lines=[String]()
            if let g=guess {
                let next=GestureSequence.name(g.gesture,english:english)
                let history=g.context.map{GestureSequence.name($0,english:english)}.joined(separator:" → ")
                if english {
                    lines.append("My tentative next guess is \(next). After \(history), I observed it \(g.agreements) of \(g.examples) recent times. I checked \(g.correctChecks)/\(g.checks) earlier forecasts correctly.")
                }else{
                    lines.append("我暂时猜下一手是\(next)。在\(history)之后，最近\(g.examples)次里有\(g.agreements)次接了它；之前独立验证的预测有\(g.correctChecks)/\(g.checks)次正确。")
                }
            }else{lines.append(english ? "I'm not confident enough about the next gesture yet.":"下一手我还没有足够把握，先不猜。")}
            if let r=lastResult {
                let expected=GestureSequence.name(r.guess.gesture,english:english),actual=GestureSequence.name(r.observed,english:english)
                lines.append(english ? "My last guess was \(expected); the next confirmed gesture was \(actual). \(r.correct ? "Correct.":"I missed it.")":
                    "上一次我猜\(expected)，实际下一手是\(actual)，\(r.correct ? "猜中了。":"没猜中。")")
            }
            return lines.joined(separator:english ? " ":"")
        }
    }

    private static let labels:[VisionHandGesture]=[.openPalm,.fist,.point,.peace]
    static func name(_ gesture:VisionHandGesture,english:Bool)->String {
        guard english else{return gesture.message}
        switch gesture {
        case .openPalm:return "an open palm"
        case .fist:return "a fist"
        case .point:return "a pointing finger"
        case .peace:return "a V sign"
        }
    }
    private static func id(_ g:VisionHandGesture)->Int {labels.firstIndex(of:g)!}

    // All clocks are monotonic capture / arrival seconds. The normal hand
    // detector runs at ~1.5 Hz; fingertip tracking may update at ~10 Hz.
    static let maximumArrivalAge=0.85
    static let independentGap=1.55
    static let minimumSpan=0.18
    static let minimumConfidence=0.60
    static let confirmationConfidence=0.64
    static let transitionGap=4.8
    static let freshObservationTTL=1.85
    static let recallTTL=20.0
    static let learnerTTL=45.0
    static let historyLimit=12

    private struct Candidate {
        let label:VisionHandGesture
        let first:Double
        var last:Double,count:Int=1,sum:Double
    }
    private struct Recorded {
        let label:VisionHandGesture,stamp:Double
    }
    private struct LocalGuess {
        let id:Int,context:[Int],examples:Int,agreements:Int
        let neural:Double,evidence:Double
        let stamp:Double
    }
    private struct Trial {
        let id:Int,stamp:Double
    }
    // Fixed hidden topology: 4 one-delay cells, 16 two-lag conjunctions,
    // 64 three-lag conjunctions. Each active neuron has four trainable
    // synaptic readout logits; no hand labels are pre-associated with a
    // successor. An explicit frequency window supports abstention only.
    private struct Neuron {
        var weights=SIMD4<Float>.zero
        var examples=[Int]()
        var lastTime = -Double.infinity
        var lastStep=0
        func fresh(_ time:Double,_ step:Int)->Bool {
            time>=lastTime && time-lastTime<=GestureSequence.learnerTTL && step>=lastStep && step-lastStep<=80
        }
        func distribution(forbidden:Int,frequency:Bool=false)->SIMD4<Float> {
            if frequency {
                var p=SIMD4<Float>(repeating:0.5);p[forbidden]=0
                for label in examples where label != forbidden {p[label]+=1}
                return p/(p.x+p.y+p.z+p.w)
            }
            var best = -Float.infinity
            for i in 0..<4 where i != forbidden {best=max(best,weights[i])}
            var p=SIMD4<Float>.zero
            for i in 0..<4 where i != forbidden {p[i]=exp(weights[i]-best)}
            return p/max(0.00001,p.x+p.y+p.z+p.w)
        }
        mutating func learn(_ target:Int,forbidden:Int,time:Double,step:Int,trainReadout:Bool) {
            if !fresh(time,step) {self=Neuron()}
            if trainReadout {
                let probabilities=distribution(forbidden:forbidden)
                var targetVector=SIMD4<Float>.zero;targetVector[target]=1
                // Online gradient step of masked cross entropy. The actual
                // next confirmed event is the only teaching label.
                let gain:Float=examples.count<5 ? 1.18:0.76
                weights=simd_clamp(weights+gain*(targetVector-probabilities),
                                   SIMD4(repeating:-5),SIMD4(repeating:5))
            }
            examples.append(target)
            if examples.count>8 {examples.removeFirst()}
            lastTime=time;lastStep=step
        }
        func estimate(forbidden:Int,minimum:Int,frequency:Bool)->(Int,Int,Double,Double)? {
            guard examples.count>=minimum else{return nil}
            let p=distribution(forbidden:forbidden,frequency:frequency)
            var winner = -1,top:Float = -1,runner:Float = -1
            for i in 0..<4 where i != forbidden {
                if p[i]>top {runner=top;top=p[i];winner=i}
                else{runner=max(runner,p[i])}
            }
            guard winner>=0,examples.last==winner else{return nil}
            let agree=examples.filter{$0==winner}.count
            let fraction=Double(agree)/Double(examples.count)
            let conservative=(Double(agree)+0.5)/(Double(examples.count)+1.5)
            guard fraction>=0.83,top>=0.70,top-runner>=0.34,conservative>=0.68 else{return nil}
            return (winner,agree,Double(top),min(Double(top),conservative))
        }
    }
    private var cells=[Neuron](repeating:Neuron(),count:84)
    private var context=[Int]()
    private var history=[Recorded]()
    private var candidate:Candidate?
    private var absence:(first:Double,last:Double,count:Int)?
    private var latch:VisionHandGesture?
    private var lastStamp:Double?
    private var lastClear:Double?
    private var lastEvent:Double?
    private var lastClock:Double?
    private var sessionStart:Double?
    private var shadow:Trial?
    private var shadowChecks=[Bool]()
    private var offered:Guess?
    private var resolved:Outcome?
    private(set) var enabled=false
    private var correct=0,guessed=0,step=0

    /// Calling true starts a new explicitly requested vision-memory session.
    /// The host calls false when sensors close or the user stops.
    func setEnabled(_ value:Bool,at time:Double) {
        clear()
        enabled=value && time.isFinite && time>=0
        lastClock=enabled ? time:nil
        sessionStart=lastClock
    }
    /// Erase all private history, logits and evidence. Keep the current
    /// enabled flag so the user may explicitly teach again in this session.
    func clear(){
        let watermark=lastClock
        cells=[Neuron](repeating:Neuron(),count:84)
        context.removeAll();history.removeAll()
        candidate=nil;absence=nil;latch=nil;lastStamp=nil;lastClear=nil;lastEvent=nil
        lastClock=enabled ? watermark:nil;sessionStart=lastClock
        offered=nil;shadow=nil;resolved=nil;shadowChecks.removeAll()
        correct=0;guessed=0;step=0
    }
    /// Use this overload when the user explicitly clears memory between
    /// camera deliveries; queued captures from before the clear are stale.
    func clear(at time:Double) {
        if time.isFinite,time>=0,lastClock.map({time >= $0}) ?? true {lastClock=time}
        clear()
    }
    private func interruptContext(resetLatch:Bool=false){
        context.removeAll();candidate=nil;absence=nil;shadow=nil;offered=nil
        if resetLatch {latch=nil}
    }
    /// Called even when Vision has not delivered another independent hand
    /// result. Timeouts affect future joins and erase old memory in RAM.
    func expire(at time:Double) {
        guard enabled,time.isFinite,time>=0,lastClock.map({time+0.000001 >= $0}) ?? true else{return}
        lastClock=time
        if let event=lastEvent,time-event>Self.learnerTTL {
            // Erase learned memory on a long hold as well, but do not
            // manufacture a release while independent samples still show
            // the same continuously held hand. Only this current latch
            // is retained, never its earlier context or prediction.
            let observingHeld=latch != nil && (lastClear.map{time-$0<=Self.freshObservationTTL} ?? false)
            let held=observingHeld ? latch:nil,previousStamp=lastStamp,previousClear=lastClear
            clear();lastClock=time
            if observingHeld {latch=held;lastStamp=previousStamp;lastClear=previousClear}
            return
        }
        if let event=lastEvent,time-event>Self.recallTTL {history.removeAll();resolved=nil}
        if let event=lastEvent,time-event>Self.transitionGap,!context.isEmpty {interruptContext()}
        if let fresh=lastStamp,time-fresh>Self.freshObservationTTL {
            // Do not permit a cached or interrupted feed to join a previous
            // sequence. A held label stays latched until a real release or
            // change; missing observations alone do not certify a release.
            interruptContext()
        }
        if let r=resolved,time-r.stamp>Self.recallTTL {resolved=nil}
        history.removeAll{time-$0.stamp>Self.recallTTL}
    }
    private var order:Int {mode == .firstOrder ? 1:3}
    private var usesFrequency:Bool {mode == .frequency}
    private func activeCells()->[(Int,[Int])] {
        let previous=context.suffix(min(order,context.count))
        var result=[(Int,[Int])]()
        for length in 1...max(1,previous.count) where length<=previous.count {
            let key=Array(previous.suffix(length))
            var i=0;for value in key {i=i*4+value}
            let offset=length==1 ? 0:(length==2 ? 4:20)
            result.append((offset+i,key))
        }
        return result
    }
    private func localGuess(at time:Double,stamp:Double)->LocalGuess? {
        guard let forbidden=context.last else{return nil}
        var provisional:Int?
        for (index,key) in activeCells().reversed() {
            let cell=cells[index]
            guard cell.fresh(time,step) else{continue}
            let required=key.count==1 ? 4:3
            if cell.examples.count<required {
                // Even a single contradictory observation of a more
                // precise context blocks extrapolating a broader guess.
                guard let recent=cell.examples.last else{continue}
                if let earlier=provisional,earlier != recent {return nil}
                provisional=recent
                continue
            }
            guard let (winner,agree,neural,evidence)=cell.estimate(forbidden:forbidden,minimum:required,frequency:usesFrequency),
                  provisional==nil || provisional==winner else{return nil}
            return LocalGuess(id:winner,context:key,examples:cell.examples.count,agreements:agree,
                              neural:neural,evidence:evidence,stamp:stamp)
        }
        return nil
    }
    private func verifyShadow(_ actual:Int,stamp:Double){
        if let prior=shadow,stamp>=prior.stamp,stamp-prior.stamp<=Self.transitionGap {
            shadowChecks.append(prior.id==actual)
            if shadowChecks.count>8 {shadowChecks.removeFirst()}
        }
        shadow=nil
    }
    private func publicGuess(_ local:LocalGuess)->Guess? {
        let hits=shadowChecks.filter{$0}.count,count=shadowChecks.count
        // Public abstention uses earlier *prequential* independent checks,
        // not training accuracy or classifier confidence.
        guard count>=2,hits>=2,shadowChecks.last==true,Double(hits)/Double(count)>=0.72 else{return nil}
        let verified=(Double(hits)+1)/(Double(count)+2)
        let evidence=min(local.evidence,verified)
        guard evidence>=0.68 else{return nil}
        return Guess(gesture:Self.labels[local.id],context:local.context.map{Self.labels[$0]},
                     examples:local.examples,agreements:local.agreements,neuralScore:local.neural,
                     evidence:evidence,checks:count,correctChecks:hits,stamp:local.stamp)
    }
    private func commit(_ item:Candidate,at time:Double)->Event {
        let label=item.label,stamp=item.last,code=Self.id(label)
        let linked=lastEvent.map({stamp>$0 && stamp-$0<=Self.transitionGap}) ?? false
        let continuation=linked && !context.isEmpty
        if !continuation {interruptContext();history.removeAll()}
        var outcome:Outcome?
        if continuation {
            // Resolve prior forecasts *before* seeing the new label in
            // training. A deliberately repeated sign is a wrong forecast
            // if one existed, but never a repeated-label learning shortcut.
            verifyShadow(code,stamp:stamp)
            if let old=offered,stamp>old.stamp,stamp-old.stamp<=Self.transitionGap {
                let result=Outcome(guess:old,observed:label,stamp:stamp)
                outcome=result;resolved=result;guessed=min(1_000_000,guessed+1)
                if result.correct {correct=min(guessed,correct+1)}
            }
            offered=nil
            if context.last != code {
                if step>=1_000_000 {
                    cells=[Neuron](repeating:Neuron(),count:84);step=0;shadowChecks.removeAll()
                }
                step+=1
                for (index,key) in activeCells() {
                    cells[index].learn(code,forbidden:key.last!,time:time,step:step,
                                       trainReadout:mode != .frozenReadout && !usesFrequency)
                }
            }else{context.removeAll()}
        }
        context=Array((context+[code]).suffix(order))
        history.append(Recorded(label:label,stamp:stamp))
        if history.count>Self.historyLimit {history.removeFirst()}
        lastEvent=stamp;latch=label
        if let local=localGuess(at:time,stamp:stamp){
            shadow=Trial(id:local.id,stamp:stamp);offered=publicGuess(local)
        }else{shadow=nil;offered=nil}
        return Event(gesture:label,stamp:stamp,confidence:item.sum/Double(item.count),
                     observations:item.count,sequenceLength:history.count,resolved:outcome,newGuess:offered)
    }

    /// Only fresh, independently updated, single-hand scalar observations
    /// can become discrete events. This overload is convenient for QA and
    /// callers that intentionally retain only scalar perception.
    @discardableResult func accept(_ gesture:VisionHandGesture?,confidence:Double,hands:Int,updated:Bool,
                                   stamp:Double,time:Double)->Event? {
        guard enabled,time.isFinite,time>=0,lastClock.map({time+0.000001 >= $0}) ?? true else{return nil}
        expire(at:time)
        guard updated,stamp.isFinite,stamp>=0,stamp<=time+0.025,time-stamp<=Self.maximumArrivalAge,
              sessionStart.map({stamp+0.000001 >= $0}) ?? true,
              lastStamp.map({stamp-$0>0.045}) ?? true else{return nil}
        // Reject out-of-order/cached inputs without extending freshness. A
        // newly observed long gap is a new context, not a new hand release.
        if let old=lastStamp,stamp-old>Self.independentGap {interruptContext()}
        lastStamp=stamp
        if hands==0 {
            guard gesture==nil else{interruptContext();return nil}
            candidate=nil
            if let prior=absence,stamp-prior.last<=Self.independentGap {
                absence=(prior.first,stamp,prior.count+1)
            }else{absence=(stamp,stamp,1)}
            if let a=absence,a.count>=2,stamp-a.first>=Self.minimumSpan {latch=nil}
            // A brief lowering between gestures is allowed, but a longer
            // gap cannot bridge unrelated demonstrations.
            if let a=absence,stamp-a.first>1.65 {interruptContext()}
            return nil
        }
        let briefRelease=absence.map{stamp-$0.first<=2.10 && stamp-$0.last<=Self.independentGap} ?? false
        absence=nil
        guard hands==1 else{interruptContext();return nil}
        guard let label=gesture,confidence.isFinite,(Self.minimumConfidence...1).contains(confidence) else{
            candidate=nil
            if let clear=lastClear,stamp-clear>1.45 {interruptContext()}
            return nil
        }
        if let clear=lastClear,stamp-clear>Self.independentGap,!briefRelease {interruptContext()}
        lastClear=stamp
        guard latch != label else{candidate=nil;return nil}
        if var current=candidate,current.label==label,stamp-current.last<=Self.independentGap,
           current.count<8,stamp-current.first<2.5 {
            current.last=stamp;current.count+=1;current.sum+=confidence;candidate=current
        }else{candidate=Candidate(label:label,first:stamp,last:stamp,sum:confidence)}
        guard let current=candidate,current.count>=2,stamp-current.first>=Self.minimumSpan,
              current.sum/Double(current.count)>=Self.confirmationConfidence else{return nil}
        candidate=nil
        return commit(current,at:time)
    }
    @discardableResult func accept(_ sample:VisionSample,at time:Double)->Event? {
        accept(sample.handGesture,confidence:sample.handConfidence,hands:sample.handCount,
               updated:sample.handUpdated && sample.handAvailable,stamp:sample.timestamp,time:time)
    }
    /// Reading a report can expire old data but never creates a forecast,
    /// changes synaptic weights or scores its own previous suggestion.
    func snapshot(at time:Double)->Snapshot {
        guard enabled,time.isFinite,time>=0,lastClock.map({time+0.000001 >= $0}) ?? true else{
            return Snapshot(enabled:enabled,recent:[],guess:nil,lastResult:nil,correct:0,guessed:0,
                            trainedTransitions:0,checkedContexts:0,correctContexts:0)
        }
        expire(at:time)
        let fresh=lastClear.map{ time >= $0 && time-$0<=Self.freshObservationTTL } ?? false
        return Snapshot(enabled:enabled,recent:history.map(\.label),guess:fresh ? offered:nil,lastResult:resolved,
                        correct:correct,guessed:guessed,trainedTransitions:step,
                        checkedContexts:shadowChecks.count,correctContexts:shadowChecks.filter{$0}.count)
    }
    #if GESTURE_QA
    var trainedWeightEnergy:Float {
        cells.reduce(Float(0)){$0+simd_length_squared($1.weights)}
    }
    #endif
}
