import Foundation

extension PlaySign {
    init(_ hand:PlayRoomHand){
        switch hand {case .rock:self = .rock;case .paper:self = .paper;case .scissors:self = .scissors}
    }
    init(_ hand:PlaySense.Choice){
        switch hand {case .rock:self = .rock;case .paper:self = .paper;case .scissors:self = .scissors}
    }
    var displayed:PlayRoomHand {
        switch self {case .rock:return .rock;case .paper:return .paper;case .scissors:return .scissors}
    }
}

/// Bounded, local practice. The only outputs before reveal are the lock state,
/// input readiness, and history of completed rounds. The model cannot see a
/// click or a gesture until it has returned an immutable decision.
final class HandMatch {
    private let mind:PlayForecast
    private let vision=PlaySense()
    private var pending:UUID?
    private var usedVision=false
    private(set) var active=false
    private(set) var state=PlayRoomState()
    private(set) var last:PlayForecast.RoundResult?
    init(mind:PlayForecast=PlayForecast()){self.mind=mind}
    var needsSamples:Bool {active && state.mode == .camera && pending != nil}
    func begin(at time:Double,camera:Bool){
        guard !active,time.isFinite else{return}
        active=true;state.cameraAvailable=camera
        lock(at:time)
    }
    private func discard(at time:Double){
        if let id=pending {mind.cancel(id);pending=nil}
        vision.cancel(at:time)
    }
    func stop(at time:Double){
        guard active else{return}
        discard(at:time)
        vision.reset();mind.reset()
        last=nil;state=PlayRoomState();active=false;usedVision=false
    }
    private func lock(at time:Double){
        guard active,pending==nil,time.isFinite else{return}
        let mode=state.mode
        state.result=nil;state.round=mind.statistics.rounds+1
        state.phase = .locking
        state.cameraProgress=nil;state.secondsRemaining=nil
        if mode == .camera && !state.cameraAvailable {state.phase = .cameraUnavailable;return}
        let turn=mind.lock()
        pending=turn.id
        if mode == .manual {state.phase = .manualReady;return}
        usedVision=true
        guard vision.arm(at:time,timeout:12) else {
            discard(at:time);state.phase = .timedOut
            return
        }
        readiness(at:time)
    }
    private func readiness(at time:Double){
        guard needsSamples else{return}
        let snap=vision.snapshot(at:time)
        state.secondsRemaining=snap.deadline.map{max(0,Int(ceil($0-time)))}
        state.cameraProgress=nil
        switch snap.status {
        case .waitingRelease:state.phase = .cameraRelease
        case .waitingHand,.unclear,.stabilizing:
            if snap.needsRelease {state.phase = .cameraRelease}
            else if snap.stableSamples>0 {
                state.phase = .cameraStabilizing
                state.cameraProgress=min(1,Float(snap.stableSamples)/Float(max(1,snap.requiredSamples)))
            }else{state.phase = .cameraReady}
        case .idle,.cancelled,.timedOut:
            discard(at:time);state.phase = .timedOut;state.secondsRemaining=nil
        case .ready:break // accept() exclusively owns delivery
        }
    }
    func tick(at time:Double,camera:Bool){
        guard active,time.isFinite else{return}
        if usedVision && !camera {
            // Final camera loss clears the session, even if the last move was
            // later followed by a manual one. A future camera round requires
            // renewed explicit interaction, never auto-resume on a fresh feed.
            stop(at:time)
            active=true;state.mode = .camera;state.phase = .cameraUnavailable
            return
        }
        state.cameraAvailable=camera
        if needsSamples {readiness(at:time)}
    }
    @discardableResult
    func perform(_ action:PlayRoomAction,at time:Double,camera:Bool)->PlayForecast.RoundResult?{
        guard active,time.isFinite else{return nil}
        tick(at:time,camera:camera)
        switch action {
        case .close:stop(at:time)
        case .restart:
            let mode=state.mode
            stop(at:time)
            active=true;state.mode=mode;state.cameraAvailable=camera
            lock(at:time)
        case .setMode(let next):
            guard next != state.mode,next != .camera || camera else{return nil}
            discard(at:time);state.mode=next
            lock(at:time)
        case .next:
            guard [.revealed,.cameraUnavailable,.timedOut].contains(state.phase) else{return nil}
            lock(at:time)
        case .choose(let value):
            guard state.mode == .manual,state.phase == .manualReady else{return nil}
            return resolve(PlaySign(value))
        }
        return nil
    }
    @discardableResult
    func offer(_ sample:VisionSample,at time:Double,camera:Bool)->PlayForecast.RoundResult?{
        guard active,time.isFinite else{return nil}
        tick(at:time,camera:camera)
        guard camera,needsSamples else{return nil}
        if let seen=vision.accept(sample,at:time) {return resolve(PlaySign(seen.choice))}
        readiness(at:time)
        return nil
    }
    private func resolve(_ opponent:PlaySign)->PlayForecast.RoundResult? {
        guard let id=pending,let result=mind.reveal(opponent,for:id) else{return nil}
        pending=nil
        let d=result.decision,s=result.statistics
        let outcome:PlayOutcome
        switch result.outcome {case .win:outcome = .starWin;case .draw:outcome = .draw;case .loss:outcome = .userWin}
        let record=PlayRound(number:d.round,user:opponent.displayed,star:d.choice.displayed,
            outcome:outcome,prediction:d.predictedOpponent?.displayed,
            evidence:d.explanation(english:false),counterfactual:Self.alternative(result,english:false))
        last=result;state.phase = .revealed
        state.result=record;state.cameraProgress=nil;state.secondsRemaining=nil
        state.history=Array((state.history+[record]).suffix(8))
        state.score=PlayScore(user:s.losses,star:s.wins,draws:s.draws)
        return result
    }
    static func alternative(_ r:PlayForecast.RoundResult,english en:Bool)->String {
        let correct=r.bestResponse.name(english:en)
        let observed=r.opponent.name(english:en)
        if r.bestResponse == r.decision.choice {
            return en ? "Against your \(observed), \(correct) was the only winning move." :
                "你出了\(observed)，我出的\(correct)是唯一能赢的手势。"
        }
        return en ? "Against your \(observed), I could have won with \(correct)." :
            "你出了\(observed)，如果我出\(correct)就能赢。"
    }
}
