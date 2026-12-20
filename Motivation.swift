import Foundation

/// Interpretable action selection on top of the trained neural outputs.
/// Variables integrate unmet needs, decay and recent rewards, all in [0,1].
/// Selection is local. Only a separate, validated movement can follow it.
struct Motivation {
    enum Goal:String,CaseIterable {
        case quiet,attend,returnGreeting,stretch,explore,practice,invite,retreat
        var description:String {
            switch self {
            case .quiet:return "安静陪伴"
            case .attend:return "看向说话的人"
            case .returnGreeting:return "回应对方的手势"
            case .stretch:return "放松肩背"
            case .explore:return "观察桌面另一侧"
            case .practice:return "改善还不熟练的动作"
            case .invite:return "问你是否想看新动作"
            case .retreat:return "先给靠近的物体让出空间"
            }
        }
    }
    struct Input {
        var brain=NeuralDrive(),sense=SenseField()
        var t:G=0,idle:Float=0,arousal:Float=0,silence:Float=0,readiness:Float=0
        var newPerson=false,engaged=false,free=false,canWalk=false
        var problem=false,canPractice=false,offer=false,maySpeak=false
        var canTalk=false,cortexAvailable=false
    }
    struct Decision {
        var goal=Goal.quiet,drive:Float=0,canStart=false
    }
    private(set) var curiosity:Float=0.22,stiffness:Float=0.06,affiliation:Float=0
    private var ranker=InitiativePolicy(),current=InitiativePolicy.Context()
    private var evaluated=[Goal:InitiativePolicy.Context]()
    var learned:[Float] {ranker.feedback}
    mutating func restore(_ snapshot:[Float]?){
        guard let snapshot=snapshot else{return}
        _=ranker.restoreFeedback(snapshot)
    }
    mutating func rate(_ goal:Goal,_ reward:Float){
        guard let i=Goal.allCases.firstIndex(of:goal),let action=InitiativePolicy.Goal(rawValue:i) else{return}
        ranker.rate(action,reward:reward,context:evaluated[goal] ?? current)
    }
    mutating func reduceInterruptions(){ranker.tooFrequent(context:current)}
    private var previous:G=0,chosen=Goal.quiet,chosenAt:G=0,lastAction:G = -1000
    private var last=[Goal:G]()
    mutating func reset(){
        self=Motivation()
    }
    mutating func commit(_ goal:Goal,_ time:G){
        evaluated[goal]=current
        last[goal]=time;lastAction=time;chosenAt=time
        switch goal {
        case .practice:curiosity*=0.16
        case .explore:curiosity*=0.88
        case .stretch:stiffness=0
        case .invite,.returnGreeting:affiliation=0
        default:break
        }
    }
    mutating func choose(_ s:Input)->Decision{
        let now=s.t
        let dt=previous>0 ? limit(Float(now-previous),0,0.65):0
        previous=now
        let b=s.brain
        let present=max(s.sense.face,s.sense.gestureEvidence)
        let relaxed:Float=s.free ? 1:0
        curiosity=limit(curiosity+dt*(0.037*relaxed+0.015*abs(b.gaze)+0.035*b.movement-0.013*b.retreat),0,1)
        stiffness=limit(stiffness+dt*(0.023*relaxed+0.0041*s.arousal-0.11*b.movement),0,1)
        let contact=limit(max(present,b.affinity)+0.13*b.hold,0,1)
        affiliation=limit(affiliation+dt*(0.27*contact-0.28*(1-contact)),0,1)
        guard s.cortexAvailable else{return Decision()}
        func since(_ g:Goal)->G {now-(last[g] ?? -1000)}
        var options=[(Goal,Float)]()
        func candidate(_ g:Goal,_ score:Float,_ enabled:Bool=true){
            guard enabled else{return}
            let priority=score+(g==chosen ? 0.032:0)
            options.append((g,limit(priority,0,1.13)))
        }
        candidate(.quiet,0.27+0.069*(1-b.movement))
        candidate(.attend,0.18+0.58*b.affinity+0.31*b.hold+0.37*abs(b.gaze),s.engaged || s.sense.hasFace || abs(b.gaze)>0.25)
        candidate(.retreat,0.54+0.58*b.retreat,b.retreat>0.34)
        if s.free && b.retreat<0.23 {
            let hello=max(s.sense.gestureEvidence,s.newPerson ? s.sense.face*0.64:0)
            candidate(.returnGreeting,0.26+0.46*hello+0.39*b.affinity+0.29*affiliation,
                      hello>0.39 && since(.returnGreeting)>16 && s.idle>0.45)
            candidate(.practice,0.23+0.53*curiosity+(s.problem ? 0.67:0)+0.07*b.movement,
                      s.canPractice && (s.problem || (s.idle>8 && since(.practice)>47)))
            candidate(.stretch,0.08+0.74*stiffness-0.13*b.hold,s.idle>15 && since(.stretch)>44 && !s.engaged)
            candidate(.explore,0.12+0.29*curiosity+0.31*min(1,s.idle/22)+0.19*b.movement-0.16*b.hold,
                      s.canWalk && s.idle>13 && since(.explore)>24 && !s.engaged)
            candidate(.invite,0.43+0.18*b.speech+0.23*affiliation+0.24*s.readiness,
                      s.offer && s.maySpeak && s.canTalk && s.silence>2.5 && s.readiness>=TurnPolicy.inviteThreshold && since(.invite)>89)
        }
        // Features exclude text, pixels, identities and absolute timestamps.
        // Frozen reward model plus eight explicitly trained residuals. Eligibility
        // and every start threshold remain independent of this ranking.
        var context=InitiativePolicy.Context()
        context.gaze=b.gaze;context.hold=b.hold;context.movement=b.movement
        context.retreat=b.retreat;context.affinity=b.affinity;context.speech=b.speech
        context.face=s.sense.face;context.gesture=s.sense.gestureEvidence;context.approach=s.sense.approach
        context.idle=s.idle;context.arousal=s.arousal;context.silence=s.silence;context.readiness=s.readiness
        context.curiosity=curiosity;context.stiffness=stiffness;context.affiliation=affiliation
        context.newPerson=s.newPerson;context.engaged=s.engaged;context.free=s.free;context.problem=s.problem
        context.canWalk=s.canWalk;context.canPractice=s.canPractice;context.offer=s.offer
        context.maySpeak=s.maySpeak;context.canTalk=s.canTalk;context.available=s.cortexAvailable
        current=context
        var eligible=[Bool](repeating:false,count:8)
        func index(_ g:Goal)->Int{Goal.allCases.firstIndex(of:g) ?? 0}
        for (g,score) in options {
            let passive=g == .quiet || g == .attend || g == .retreat
            let floor:Float=g == .practice && s.problem ? 0.45:0.60
            eligible[index(g)]=passive || (score>=floor && now-lastAction>2.8)
        }
        let adjustment=ranker.biases(context,eligible:eligible)
        var best:(Goal,Float)=(.quiet,0),top:Float = -2
        for (g,score) in options where eligible[index(g)] {
            let value=score+adjustment[index(g)]
            if value>top {top=value;best=(g,score)}
        }
        if best.0 != chosen {chosen=best.0;chosenAt=now}
        let passive=best.0 == .quiet || best.0 == .attend || best.0 == .retreat
        let threshold:Float=best.0 == .practice && s.problem ? 0.45:0.60
        let delay:G=best.0 == .returnGreeting ? 0.08:0.30
        let canStart = !passive && s.free && now-chosenAt>=delay && now-lastAction>2.8 && best.1>=threshold
        return Decision(goal:best.0,drive:min(1,best.1),canStart:canStart)
    }
}
