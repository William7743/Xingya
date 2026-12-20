import Foundation

/// State of the simulated light. No controller has access to its rotation,
/// gains or nonlinear drift. No randomness is consumed while rendering.
private struct StarCurrent {
    private let rotation: Double
    private let horizontal,vertical,phase,bend: Double
    private let offset:StarVector
    private struct Carry {
        let x,y:StarVector
        var previous:StarVector
    }
    private var carry:Carry?
    private struct Random {
        var state:UInt64
        mutating func unit()->Double {
            state &+= 0x9e3779b97f4a7c15
            var z=state
            z=(z ^ (z>>30)) &* 0xbf58476d1ce4e5b9
            z=(z ^ (z>>27)) &* 0x94d049bb133111eb
            z=z ^ (z>>31)
            return Double(z>>11)*0x1.0p-53
        }
    }
    init(seed:UInt64,inertia:Bool,changing old:Self?=nil){
        var r=Random(state:seed)
        if let previous=old {
            rotation=previous.rotation+Double.pi*(0.58+0.84*r.unit())
        }else{rotation=2*Double.pi*r.unit()}
        horizontal=0.77+0.46*r.unit();vertical=0.77+0.46*r.unit()
        phase=r.unit()*2*Double.pi;bend=0.025+0.051*r.unit()
        offset=StarVector(r.unit()-0.5,r.unit()-0.5)*0.056
        if inertia {
            // A rotated anisotropic response to one measured gesture. The
            // operator norm never exceeds 0.30. No recursive accumulation.
            let angle=2*Double.pi*r.unit()
            let x=StarVector(cos(angle),sin(angle))*(0.20+0.10*r.unit())
            let y=StarVector(-sin(angle),cos(angle))*(0.20+0.10*r.unit())
            carry=Carry(x:x,y:y,previous:old?.carry?.previous ?? .zero)
        }
    }
    mutating func commit(_ measured:StarVector) {
        carry?.previous=measured
    }
    func response(_ measured:StarVector,fraction:Double)->StarVector {
        let p=max(0,min(1,fraction))
        let a=cos(rotation),b=sin(rotation)
        let x=measured.x*horizontal,y=measured.y*vertical
        let raw=StarVector(a*x-b*y,b*x+a*y)
        let side=StarVector(sin(2.1*x+0.8*y+phase)-sin(phase),
                            sin(1.7*y-0.73*x-phase)+sin(phase))
        let immediate=raw + side*bend + offset*p
        guard let carry else{return immediate}
        let lag=carry.x*carry.previous.x+carry.y*carry.previous.y
        return immediate+lag*(p*p*(3-2*p))
    }
}

/// Value semantics let an interrupted flight discard its pending decision.
/// Neither controller receives the world's coefficients or wind seed.
enum StarCourseMind {
    case direct(StarMind)
    case temporal(TemporalMind)

    var learned:Int {
        switch self {case .direct(let m):return m.learned;case .temporal(let m):return m.learned}
    }
    var resets:Int {
        switch self {case .direct(let m):return m.resets;case .temporal(let m):return m.resets}
    }
    var pending:StarMind.Proposal? {
        switch self {case .direct(let m):return m.pending;case .temporal(let m):return m.pending}
    }
    mutating func propose(desired:StarVector?)->StarMind.Proposal? {
        switch self {
        case .direct(var m):
            let p=m.propose(desired:desired);self = .direct(m);return p
        case .temporal(var m):
            let p=m.propose(desired:desired);self = .temporal(m);return p
        }
    }
    mutating func observe(id:UInt64,actual:StarVector,before:StarVector,after:StarVector)->StarMind.Event {
        switch self {
        case .direct(var m):
            let e=m.observe(id:id,actual:actual,before:before,after:after);self = .direct(m);return e
        case .temporal(var m):
            let e=m.observe(id:id,actual:actual,before:before,after:after);self = .temporal(m);return e
        }
    }
    @discardableResult mutating func cancel(id:UInt64)->Bool {
        switch self {
        case .direct(var m):
            let ok=m.cancel(id:id);self = .direct(m);return ok
        case .temporal(var m):
            let ok=m.cancel(id:id);self = .temporal(m);return ok
        }
    }
}

/// Goal-directed two-dimensional interaction. World-space units are a typical
/// displacement per stroke. A reversible projection keeps the visible star
/// inside its circular field. The learner only sees sensory before/after data.
struct StarCourse {
    static let step=0.64
    static let tolerance=0.056
    static let budget=20
    private var current:StarCurrent
    let inertia:Bool
    private(set) var mind:StarCourseMind
    private(set) var position=StarVector.zero
    private(set) var target=StarVector(0.46,0.36)
    private(set) var trail:[StarVector]=[]
    private(set) var attempts=0
    private(set) var reached=false
    private(set) var predictionError:Double?
    private(set) var lastEvent:StarMind.Event?
    private(set) var lastIntent:StarMind.Intent?
    private(set) var lastDestination:StarVector?
    private(set) var sensorPrediction:StarVector?
    private(set) var totalGoals=0
    private(set) var oldExperience=0
    private(set) var predictionHistory:[Double]=[]
    private(set) var interrupted=false
    init(modelSeed:UInt64,windSeed:UInt64,inertia:Bool=false){
        self.inertia=inertia
        mind = inertia ? .temporal(TemporalMind(seed:modelSeed)) : .direct(StarMind(seed:modelSeed))
        current=StarCurrent(seed:windSeed,inertia:inertia)
    }
    private static func project(_ p:StarVector)->StarVector {
        let v=p*step
        return v/sqrt(1+v.starNorm2)
    }
    private static func unproject(_ point:StarVector)->StarVector{
        point/(step*sqrt(max(1e-10,1-point.starNorm2)))
    }
    var star:StarVector {Self.project(position)}
    var predicted:StarVector?{
        guard mind.learned>0,let proposal=mind.pending else{return nil}
        return Self.project(position+proposal.forecast.displacement)
    }
    var distance:Double {(star-target).starLength}
    private var desired:StarVector {(Self.unproject(target)-position).starLimited(1.15)}
    /// Change the physics without changing the learned coefficients or telling
    /// the policy how the response has changed.
    mutating func switchWind(_ seed:UInt64){
        guard mind.pending==nil else{return}
        current=StarCurrent(seed:seed,inertia:inertia,changing:current)
    }
    @discardableResult mutating func choose(_ point:StarVector)->Bool {
        guard point.starNorm2<=0.780001*0.780001,mind.pending==nil,
              (point-star).starLength>Self.tolerance else{return false}
        target=point;reached=false;attempts=0;trail=[star]
        predictionHistory=[];predictionError=nil;lastEvent=nil;lastIntent=nil
        lastDestination=nil;sensorPrediction=nil;interrupted=false
        return true
    }
    mutating func begin() {
        guard mind.pending==nil else{return}
        oldExperience=mind.learned;interrupted=false
        if attempts>=Self.budget || attempts==0 {
            attempts=0;trail=[star];predictionHistory=[];predictionError=nil
        }
    }
    mutating func plan()->StarMind.Proposal? {
        guard !reached,!interrupted,mind.pending==nil,attempts<Self.budget else{return nil}
        let offset=desired
        return mind.propose(desired:offset)
    }
    func visibleStar(measured:StarVector,fraction:Double)->StarVector {
        guard mind.pending != nil,measured.starNorm2<=1.1025,fraction.isFinite else{return star}
        return Self.project(position+current.response(measured,fraction:fraction))
    }
    @discardableResult mutating func cancel()->Bool{
        interrupted=true
        if let token=mind.pending?.id {return mind.cancel(id:token)}
        return false
    }
    /// Commit a single completed stroke. Holding a pose, losing tracking, or
    /// stopping halfway through can never generate extra training samples.
    @discardableResult mutating func accept(id:UInt64,actual:StarVector)->Bool {
        guard let trial=mind.pending,trial.id==id,!interrupted,actual.starNorm2<=1.1025 else{return false}
        let after=position+current.response(actual,fraction:1)
        let predicted=self.predicted
        let observed=Self.project(after)
        let event=mind.observe(id:id,actual:actual,before:Self.unproject(star),after:Self.unproject(observed))
        guard event != .stale && event != .invalid else{return false}
        current.commit(actual)
        position=after;lastIntent=trial.intent;lastEvent=event;attempts+=1
        sensorPrediction=predicted
        if let forecast=predicted {
            let e=(forecast-observed).starLength;predictionError=e
            predictionHistory.append(e)
        }else {predictionError=nil}
        lastDestination=observed;trail.append(observed)
        if distance<=Self.tolerance {
            reached=true;totalGoals+=1
        }
        return true
    }
}
