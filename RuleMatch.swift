import Foundation

extension RuleSign {
    var hand:PlayHand.Sign {
        switch self {case .fist:return .rock;case .palm:return .paper;case .point:return .point;case .peace:return .scissors}
    }
    var rawLabel:VisionHandGesture {
        switch self {case .fist:return .fist;case .palm:return .openPalm;case .point:return .point;case .peace:return .peace}
    }
    init(_ h:VisionHandGesture) {
        switch h {case .fist:self = .fist;case .openPalm:self = .palm;case .point:self = .point;case .peace:self = .peace}
    }
    func label(_ en:Bool)->String {
        (en ? ["fist","open palm","index finger","peace sign"]:["拳头","手掌","食指","耶"])[rawValue]
    }
}

/// The participant keeps the rule private. No label, reward or rule is
/// available at decision time. One answer must precede exactly one grade.
final class RuleMatch {
    private let vision=RuleSense()
    private(set) var mind=DendriticRuleMind()
    private(set) var state=RuleRoomState()
    private(set) var active=false
    private(set) var usedCamera=false
    private var latest:Double=0
    var needsSamples:Bool {active && state.camera && state.available && (state.stage == .release || state.stage == .observe)}

    func start(_ camera:Bool,at t:Double) {
        guard !active,t.isFinite,t>=0 else{return}
        stop()
        latest=t;active=true;state.available=camera;state.tilt=mind.tilt
    }
    func stop(){
        active=false;state=RuleRoomState();mind=DendriticRuleMind()
        vision.reset();usedCamera=false;latest=0
    }
    private func prepare(at t:Double){
        vision.reset()
        state.pending=nil;state.progress=0;state.seconds=0
        if !state.camera {state.stage = .ready;return}
        guard state.available else{state.stage = .noCamera;return}
        usedCamera=true
        if vision.arm(at:t,timeout:12) {state.stage = .release;state.seconds=12}
        else {state.stage = .timeout}
    }
    func tick(_ camera:Bool,at t:Double){
        guard active,t.isFinite,t>=latest else{return}
        latest=t
        // Losing a camera used by this game clears the whole temporary
        // session, even if the user has since switched to manual input.
        if usedCamera && !camera {
            stop();active=true;latest=t;state.camera=true;state.stage = .noCamera
            state.tilt=mind.tilt
            return
        }
        state.available=camera
        guard needsSamples else{return}
        let s=vision.snapshot(at:t)
        state.seconds=max(0,min(12,Int(ceil((s.deadline ?? t)-t))))
        if s.status == .timedOut {state.stage = .timeout;state.progress=0;return}
        state.stage=s.needsRelease ? .release:.observe
        state.progress=s.needsRelease ? min(0.9,Float(s.releaseSamples)/4) :
            min(0.95,Float(s.stableSamples)/Float(max(s.requiredSamples,1)))
    }
    private func commit(_ cue:RuleSign)->RuleExchange?{
        guard state.pending==nil,let d=mind.decide(cue.rawValue),let sign=RuleSign(rawValue:d.answer) else{return nil}
        let e=RuleExchange(index:state.turn,cue:cue,response:sign,before:mind.tilt)
        state.pending=e;state.stage = .answer;state.progress=0;state.seconds=0
        return e
    }
    private func grade(_ correct:Bool?,at t:Double){
        guard state.stage == .answer,var row=state.pending,row.index==state.turn else{return}
        row.correct=correct
        if let grade=correct {
            mind.feedback(cue:row.cue.rawValue,answer:row.response.rawValue,correct:grade)
            state.graded+=1
            if grade {state.score+=1}
        }
        row.after=mind.tilt;state.tilt=mind.tilt
        state.history.append(row)
        if state.history.count>6 {state.history.removeFirst()}
        state.turn+=1
        prepare(at:t)
    }
    @discardableResult func perform(_ action:RuleRoomAction,camera:Bool,at t:Double)->RuleExchange?{
        guard active else{return nil}
        if case .close=action {stop();return nil}
        guard t.isFinite,t>=latest else{return nil}
        let lost=usedCamera && !camera
        tick(camera,at:t)
        if lost {return nil}
        switch action{
        case .present(let cue):
            guard state.stage == .ready,!state.camera else{return nil}
            return commit(cue)
        case .judge(let ok):grade(ok,at:t)
        case .skip:grade(nil,at:t)
        case .camera(let enabled):
            guard state.stage != .answer,enabled != state.camera,!enabled || state.available else{return nil}
            state.camera=enabled;prepare(at:t)
        case .retry:
            if state.camera && (state.stage == .timeout || state.stage == .noCamera) {prepare(at:t)}
        case .restart:
            stop();start(camera,at:t)
        case .close:stop()
        }
        return nil
    }
    func offer(_ sample:VisionSample,camera:Bool,at t:Double)->RuleExchange?{
        guard active,t.isFinite,t>=latest else{return nil}
        tick(camera,at:t)
        guard needsSamples else{return nil}
        if let result=vision.accept(sample,at:t) {return commit(RuleSign(result.gesture))}
        tick(camera,at:t)
        return nil
    }
}
