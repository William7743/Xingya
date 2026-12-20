import Foundation

/// A deliberately round-scoped, one-shot stabilizer for existing Vision hand
/// labels. It neither owns camera input nor knows the companion's choice,
/// a winner, a game, or any action. The host alone authorizes each arm.
final class PlaySense {
    enum Choice:String,Equatable {
        case rock,paper,scissors
        var gesture:VisionHandGesture {
            switch self {
            case .rock:return .fist
            case .paper:return .openPalm
            case .scissors:return .peace
            }
        }
        fileprivate init?(_ gesture:VisionHandGesture){
            switch gesture {
            case .fist:self = .rock
            case .openPalm:self = .paper
            case .peace:self = .scissors
            case .point:return nil
            }
        }
    }
    enum Status:String,Equatable {
        case idle,waitingRelease,waitingHand,unclear,stabilizing,ready,timedOut,cancelled
        var active:Bool {
            switch self {
            case .waitingRelease,.waitingHand,.unclear,.stabilizing:return true
            default:return false
            }
        }
    }
    enum Issue:String,Equatable {
        case multiplePeople,multipleHands,unrecognized,unsupported,lowConfidence,changed,unavailable,interrupted
    }
    struct Result:Equatable {
        let choice:Choice
        var gesture:VisionHandGesture {choice.gesture}
        let stamp:Double
        let receivedAt:Double
        let confidence:Double
        let observations:Int
        let latency:Double
    }
    struct Snapshot:Equatable {
        let status:Status
        let issue:Issue?
        let result:Result?
        let armedAt:Double?
        let deadline:Double?
        let stableSamples:Int
        let requiredSamples:Int
        let needsRelease:Bool
        var active:Bool {status.active}
    }

    // VisionSense's increasing stamp records frame capture, handUpdated
    // marks the independent hand request. The confidence supplied by Vision
    // is the minimum joint confidence, not a calibrated pose probability.
    private static let maximumArrivalAge=0.85
    private static let maximumGap=1.55
    private static let independence=0.045
    private static let minimumConfidence=0.62
    private static let ordinaryMean=0.66
    private static let strongConfidence=0.82
    private static let strongSpan=0.30
    private static let ordinarySpan=0.38
    private static let releaseSpan=0.18
    private static let rounding=1e-9

    private struct Observation {
        let stamp:Double
        let confidence:Double
    }
    private struct Candidate {
        let choice:Choice
        private(set) var observations:[Observation]
        init(choice:Choice,stamp:Double,confidence:Double){
            self.choice=choice;observations=[Observation(stamp:stamp,confidence:confidence)]
        }
        mutating func append(stamp:Double,confidence:Double){
            observations.append(Observation(stamp:stamp,confidence:confidence))
            if observations.count>12 {observations.removeFirst()}
        }
        var count:Int {observations.count}
        var span:Double {observations.last!.stamp-observations.first!.stamp}
        var strong:Bool {observations.allSatisfy{$0.confidence>=PlaySense.strongConfidence}}
        var mean:Double {observations.reduce(0){$0+$1.confidence}/Double(count)}
        var required:Int {strong ? 2:3}
        var confirmed:Bool {
            (strong && count>=2 && span+PlaySense.rounding>=PlaySense.strongSpan) ||
            (count>=3 && span+PlaySense.rounding>=PlaySense.ordinarySpan && mean+PlaySense.rounding>=PlaySense.ordinaryMean)
        }
    }
    private struct Absence {
        let first:Double
        var last:Double
        var count:Int
    }

    private var status:Status = .idle
    private var issue:Issue?
    private var result:Result?
    private var armedAt:Double?
    private var deadline:Double?
    private var lastClock:Double?
    private var lastFrame:Double?
    private var lastHand:Double?
    private var candidate:Candidate?
    private var absence:Absence?
    private var hasArmed=false
    private var needsRelease=false

    init(){}

    /// Start exactly one host-authorized attempt. An already-active attempt
    /// cannot be superseded with a second arm. After the first attempt every
    /// new arm (even a timeout/cancellation retry) needs release evidence.
    @discardableResult func arm(at time:Double,timeout:Double=8)->Bool {
        guard timeout.isFinite,timeout>0,timeout<=30,time.isFinite,time>=0,
              (time+timeout).isFinite,time+timeout>time else{return false}
        guard advance(to:time),!status.active else{return false}
        armedAt=time;deadline=time+timeout;lastFrame=nil;lastHand=nil
        candidate=nil;absence=nil;issue=nil;result=nil
        needsRelease=hasArmed;hasArmed=true
        status=needsRelease ? .waitingRelease:.waitingHand
        return true
    }

    /// Process a sample at its delivery time. Only a first confirmed result
    /// returns non-nil. The snapshot is merely an explanatory readback.
    @discardableResult func accept(_ sample:VisionSample,at time:Double)->Result? {
        guard advance(to:time),status.active,let armedAt,let deadline else{return nil}
        let stamp=sample.timestamp
        guard stamp.isFinite,stamp>armedAt,stamp<deadline,stamp<=time,
              time-stamp<=Self.maximumArrivalAge+Self.rounding,lastFrame.map({stamp>$0}) ?? true else{return nil}
        lastFrame=stamp

        // A fresh face observation may invalidate evidence even when the
        // hand label is cached. It can never add hand/release evidence.
        if sample.faceCount>1 {
            reject(.multiplePeople,requireRelease:true);return nil
        }
        if sample.faceCount<0 {reject(.unrecognized);return nil}
        guard sample.handUpdated else{return nil}
        guard lastHand.map({stamp-$0+Self.rounding>=Self.independence}) ?? true else{return nil}
        if let last=lastHand,stamp-last>Self.maximumGap+Self.rounding {interrupt()}
        lastHand=stamp
        guard sample.handAvailable else{reject(.unavailable);return nil}
        if sample.handCount>1 {reject(.multipleHands,requireRelease:true);return nil}
        guard sample.handConfidence.isFinite,(0...1).contains(sample.handConfidence) else{
            reject(.lowConfidence);return nil
        }
        if sample.handCount==0 && sample.handGesture==nil && sample.handConfidence==0 {
            observeAbsence(stamp);return nil
        }
        absence=nil
        guard sample.handCount==1,let gesture=sample.handGesture else{reject(.unrecognized);return nil}
        guard let choice=Choice(gesture) else{reject(.unsupported);return nil}
        guard sample.handConfidence>=Self.minimumConfidence else{reject(.lowConfidence);return nil}
        guard !needsRelease else {
            candidate=nil;issue=nil;status = .waitingRelease;return nil
        }
        if var prior=candidate,prior.choice==choice {
            prior.append(stamp:stamp,confidence:sample.handConfidence)
            candidate=prior;issue=nil
        }else{
            let changed=candidate != nil
            candidate=Candidate(choice:choice,stamp:stamp,confidence:sample.handConfidence)
            issue=changed ? .changed:nil
        }
        status = .stabilizing
        guard let item=candidate,item.confirmed else {
            if let item=candidate,item.count>=item.required,item.mean+Self.rounding<Self.ordinaryMean {issue = .lowConfidence}
            return nil
        }
        let confirmed=Result(choice:item.choice,stamp:stamp,receivedAt:time,
            confidence:item.mean,observations:item.count,latency:time-armedAt)
        result=confirmed;status = .ready;issue=nil
        return confirmed
    }

    private func observeAbsence(_ stamp:Double){
        candidate=nil;issue=nil
        guard needsRelease else {absence=nil;status = .waitingHand;return}
        if var old=absence,stamp-old.last<=Self.maximumGap+Self.rounding {
            old.last=stamp;old.count+=1;absence=old
        }else{absence=Absence(first:stamp,last:stamp,count:1)}
        if let cleared=absence,cleared.count>=2,stamp-cleared.first+Self.rounding>=Self.releaseSpan {
            needsRelease=false;absence=nil;status = .waitingHand
        }else {status = .waitingRelease}
    }
    private func reject(_ reason:Issue,requireRelease:Bool=false){
        candidate=nil;absence=nil;issue=reason
        if requireRelease{needsRelease=true}
        status=needsRelease ? .waitingRelease:.unclear
    }
    private func interrupt(){
        candidate=nil;absence=nil;issue = .interrupted
        status=needsRelease ? .waitingRelease:.waitingHand
    }
    private func advance(to time:Double)->Bool {
        guard time.isFinite,time>=0,lastClock.map({time >= $0}) ?? true else{return false}
        lastClock=time
        if status.active {
            if let deadline,time>=deadline {
                status = .timedOut;issue=nil;candidate=nil;absence=nil;needsRelease=false;result=nil
            }else if let last=lastHand,time-last>Self.maximumGap+Self.maximumArrivalAge {
                // A legitimate delayed observation within the capture-gap
                // limit may still arrive. Only then discard stale evidence.
                if candidate != nil || absence != nil || status == .unclear || status == .stabilizing ||
                    (status == .waitingRelease && issue != nil && issue != .interrupted) {
                    interrupt()
                }
            }
        }
        return true
    }
    func snapshot(at time:Double)->Snapshot {
        _=advance(to:time)
        return Snapshot(status:status,issue:issue,result:result,armedAt:armedAt,deadline:deadline,
            stableSamples:candidate?.count ?? 0,requiredSamples:candidate?.required ?? 3,needsRelease:needsRelease)
    }
    @discardableResult func cancel(at time:Double)->Bool {
        guard advance(to:time),status.active else{return false}
        status = .cancelled;issue=nil;candidate=nil;absence=nil;result=nil;needsRelease=false
        return true
    }
    /// A completely new, explicitly authorized game/session can reset the
    /// round history. Merely ending or timing out a round is not this reset.
    func reset(){
        status = .idle;issue=nil;result=nil;armedAt=nil;deadline=nil
        lastClock=nil;lastFrame=nil;lastHand=nil;candidate=nil;absence=nil
        hasArmed=false;needsRelease=false
    }
}
