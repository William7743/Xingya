import Foundation

/// A deliberately round-scoped, one-shot stabilizer for existing Vision hand
/// labels. It neither owns camera input nor knows the companion's choice,
/// a game rule, or any action. The host alone authorizes each arm.
final class RuleSense {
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
        case noFace,lowFaceConfidence,multiplePeople,multipleHands,unrecognized,
             lowConfidence,changed,unavailable,interrupted,lateCapture
    }
    struct Result:Equatable {
        let gesture:VisionHandGesture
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
        let releaseSamples:Int
        var active:Bool {status.active}
    }

    // VisionSense's increasing stamp records frame capture, handUpdated
    // marks the independent hand request. The confidence supplied by Vision
    // is the minimum joint confidence, not a calibrated pose probability.
    private static let maximumArrivalAge=0.85
    private static let maximumGap=1.25
    private static let independence=0.045
    private static let minimumConfidence=0.62
    private static let ordinaryMean=0.66
    private static let strongConfidence=0.82
    private static let strongSpan=0.30
    private static let ordinarySpan=0.38
    private static let releaseSpan=0.45
    private static let minimumFaceConfidence=0.50
    private static let rounding=1e-9

    private struct Observation {
        let stamp:Double
        let confidence:Double
    }
    private struct Candidate {
        let gesture:VisionHandGesture
        private(set) var observations:[Observation]
        init(gesture:VisionHandGesture,stamp:Double,confidence:Double){
            self.gesture=gesture;observations=[Observation(stamp:stamp,confidence:confidence)]
        }
        mutating func append(stamp:Double,confidence:Double){
            observations.append(Observation(stamp:stamp,confidence:confidence))
            if observations.count>12 {observations.removeFirst()}
        }
        var count:Int {observations.count}
        var span:Double {observations.last!.stamp-observations.first!.stamp}
        var strong:Bool {observations.allSatisfy{$0.confidence>=RuleSense.strongConfidence}}
        var mean:Double {observations.reduce(0){$0+$1.confidence}/Double(count)}
        var required:Int {strong ? 2:3}
        var confirmed:Bool {
            (strong && count>=2 && span+RuleSense.rounding>=RuleSense.strongSpan) ||
            (count>=3 && span+RuleSense.rounding>=RuleSense.ordinarySpan && mean+RuleSense.rounding>=RuleSense.ordinaryMean)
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
    private var validAfter:Double?
    private var needsRelease=false

    init(){}

    /// Each host-authorized attempt begins with an independently confirmed
    /// empty hand phase, including the first attempt after reset.
    @discardableResult func arm(at time:Double,timeout:Double=8)->Bool {
        guard timeout.isFinite,timeout>0,timeout<=30,time.isFinite,time>=0,
              (time+timeout).isFinite,time+timeout>time else{return false}
        guard advance(to:time),!status.active else{return false}
        armedAt=time;deadline=time+timeout;lastFrame=nil;lastHand=nil
        candidate=nil;absence=nil;issue=nil;result=nil;validAfter=time
        needsRelease=true;status = .waitingRelease
        return true
    }

    /// Process a sample at its delivery time. Only a first confirmed result
    /// returns non-nil. The snapshot is merely an explanatory readback.
    @discardableResult func accept(_ sample:VisionSample,at time:Double)->Result? {
        guard advance(to:time),status.active,let armedAt,let deadline else{return nil}
        let stamp=sample.timestamp
        guard stamp.isFinite,stamp>armedAt,stamp>(validAfter ?? armedAt),stamp<deadline,stamp<=time,
              lastFrame.map({stamp>$0}) ?? true else{return nil}
        lastFrame=stamp
        guard time-stamp<=Self.maximumArrivalAge+Self.rounding else{
            requireRelease(.lateCapture,after:time);return nil
        }

        // Face information is fresh even on a cached hand frame. Loss of
        // single-person continuity invalidates both release and pose evidence.
        if sample.faceCount>1 {requireRelease(.multiplePeople,after:stamp);return nil}
        if sample.faceCount==0 {requireRelease(.noFace,after:stamp);return nil}
        if sample.faceCount<0 {requireRelease(.unrecognized,after:stamp);return nil}
        guard sample.faceConfidence.isFinite,(Self.minimumFaceConfidence...1).contains(sample.faceConfidence) else{
            requireRelease(.lowFaceConfidence,after:stamp);return nil
        }
        guard sample.handAvailable else{requireRelease(.unavailable,after:stamp);return nil}
        guard sample.handUpdated else{return nil}
        guard lastHand.map({stamp-$0+Self.rounding>=Self.independence}) ?? true else{return nil}
        if let last=lastHand,stamp-last>Self.maximumGap+Self.rounding {
            // This fresh frame begins a new release phase, so a genuine
            // empty observation here may be its first piece of evidence.
            requireRelease(.interrupted)
        }
        lastHand=stamp
        if sample.handCount>1 {requireRelease(.multipleHands,after:stamp);return nil}
        if sample.handCount<0 {requireRelease(.unrecognized,after:stamp);return nil}
        guard sample.handConfidence.isFinite,(0...1).contains(sample.handConfidence) else{
            requireRelease(.lowConfidence,after:stamp);return nil
        }
        if sample.handCount==0 {
            guard sample.handGesture==nil,sample.handConfidence==0 else{
                requireRelease(.unrecognized,after:stamp);return nil
            }
            observeAbsence(stamp);return nil
        }
        absence=nil
        guard sample.handCount==1,let gesture=sample.handGesture else{reject(.unrecognized);return nil}
        guard sample.handConfidence>=Self.minimumConfidence else{reject(.lowConfidence);return nil}
        guard !needsRelease else {
            candidate=nil;issue=nil;status = .waitingRelease;return nil
        }
        if var prior=candidate,prior.gesture==gesture {
            prior.append(stamp:stamp,confidence:sample.handConfidence)
            candidate=prior;issue=nil
        }else{
            let changed=candidate != nil
            candidate=Candidate(gesture:gesture,stamp:stamp,confidence:sample.handConfidence)
            issue=changed ? .changed:nil
        }
        status = .stabilizing
        guard let item=candidate,item.confirmed else {
            if let item=candidate,item.count>=item.required,item.mean+Self.rounding<Self.ordinaryMean {issue = .lowConfidence}
            return nil
        }
        let confirmed=Result(gesture:item.gesture,stamp:stamp,receivedAt:time,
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
    private func reject(_ reason:Issue){
        candidate=nil;absence=nil;issue=reason
        status=needsRelease ? .waitingRelease:.unclear
    }
    private func requireRelease(_ reason:Issue,after watermark:Double?=nil){
        candidate=nil;absence=nil;lastHand=nil;issue=reason
        needsRelease=true;status = .waitingRelease
        if let watermark {validAfter=max(validAfter ?? watermark,watermark)}
    }
    private func advance(to time:Double)->Bool {
        guard time.isFinite,time>=0,lastClock.map({time >= $0}) ?? true else{return false}
        lastClock=time
        if status.active {
            if let deadline,time>=deadline {
                status = .timedOut;issue=nil;candidate=nil;absence=nil;needsRelease=false;result=nil
            }else if let last=lastHand,time-last>Self.maximumGap+Self.maximumArrivalAge {
                // No candidate or completed release survives an extended
                // missing-hand interval, including when merely waiting.
                requireRelease(.interrupted,after:time)
            }
        }
        return true
    }
    func snapshot(at time:Double)->Snapshot {
        _=advance(to:time)
        return Snapshot(status:status,issue:issue,result:result,armedAt:armedAt,deadline:deadline,
            stableSamples:candidate?.count ?? 0,requiredSamples:candidate?.required ?? 3,needsRelease:needsRelease,
            releaseSamples:absence?.count ?? 0)
    }
    /// A host pause or explicit continuity interruption starts a new empty
    /// phase without extending the deadline. Any queued capture at or before
    /// this call is stale for the remainder of the attempt.
    @discardableResult func interrupt(at time:Double)->Bool {
        guard advance(to:time),status.active else{return false}
        requireRelease(.interrupted,after:time)
        return true
    }
    @discardableResult func cancel(at time:Double)->Bool {
        guard advance(to:time),status.active else{return false}
        status = .cancelled;issue=nil;candidate=nil;absence=nil;result=nil;needsRelease=false
        return true
    }
    /// Reset local state. Even the next first arm still requires release.
    func reset(){
        status = .idle;issue=nil;result=nil;armedAt=nil;deadline=nil
        lastClock=nil;lastFrame=nil;lastHand=nil;candidate=nil;absence=nil
        validAfter=nil;needsRelease=false
    }
}
