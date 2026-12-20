import Foundation
import simd

/// A free-space stroke and a repositioning interval. Only the stroke can
/// push a light. A short still interval ensures both endpoints are measured
/// even at 20 Hz. Screen x has the same meaning for either hand.
private struct StarStroke {
    let proposal:StarMind.Proposal
    let left:Bool
    let start:V
    let end:V
    let previous:V
    let glide:Double
    let sweep:Double
    let travel:Double
    static let gain:Float=1.20
    init(_ proposal:StarMind.Proposal,left:Bool,previous:V?){
        let x=Float(proposal.command.x)*(left ? 1 : -1)
        let y=Float(proposal.command.y)
        let end=V(x*Self.gain*0.5,y*Self.gain*0.5,0.12)
        let start = -end
        self.proposal=proposal;self.left=left;self.start=start;self.end=end
        self.previous=previous ?? start
        let gap=Double(simd_distance(previous ?? start,start))
        glide=previous==nil ? 0:0.28+0.43*gap
        sweep=0.56+0.46*proposal.command.starLength
        travel=glide+0.092+sweep+0.12
    }
    private func smooth(_ u:Double)->Float {
        let x=Float(max(0,min(1,u)))
        return x*x*x*(10+x*(-15+6*x))
    }
    func step(_ t:Double)->Float { smooth((t-glide-0.092)/sweep) }
    func input(_ current:V,from first:V)->StarVector{
        let delta=(current-first)/Self.gain
        return StarVector(Double((left ? 1 : -1)*delta.x),Double(delta.y))
    }
    var route:ArmRoute {
        ArmRoute(left:left,duration:travel,sample:{t in
            if t<glide {return previous+(start-previous)*smooth(t/glide)}
            return start+(end-start)*step(t)
        },source:"送星星回家",attempted:1,usedCortex:false,usedFly:false,sector:nil)
    }
}

/// One bounded run on the actual arm. A full gesture is committed before
/// deciding whether another gesture would help. Every response is computed
/// from the measured joint state; a command can never substitute for a tip.
final class StarFlight {
    let left:Bool
    private(set) var course:StarCourse
    private(set) var next:StarMind.Proposal?
    private var stroke:StarStroke
    private var origin:V?
    let motion:ArmPerformance
    private(set) var current:StarVector
    private(set) var targetPrediction:StarVector?
    private(set) var elapsed=0.0
    private(set) var phase:Float=0
    private(set) var reason=""
    private(set) var peakError:Float=0
    private(set) var finished=false
    private(set) var successful=false
    private(set) var peakMismatch=0.0
    private(set) var captures=0
    var update:((StarFlight,Bool)->Void)?
    var didFinish:((StarFlight)->Void)?

    init?(_ initial:StarCourse,left:Bool,avatar:Avatar,ink:AirInk,map:LearnedArmMap,reflex:ArmReflex){
        var active=initial
        active.begin()
        guard let proposal=active.plan() else{return nil}
        let step=StarStroke(proposal,left:left,previous:nil)
        guard let movement=ArmPerformance(step.route,avatar:avatar,ink:ink,map:map,reflex:reflex) else{return nil}
        self.left=left;course=active;stroke=step;next=proposal
        current=active.star;targetPrediction=active.predicted
        motion=movement;motion.title="送星星回家";motion.showsInk=false
        movement.onMeasuredFrame={ [weak self] _,p,t,s in self?.measured(p,t,s) }
        movement.onAdvance={ [weak self] run in self?.advance(run) }
        movement.onFinish={ [weak self] run in self?.finish(run) }
    }
    private func measured(_ point:V,_ t:Double,_ seconds:Double){
        elapsed=seconds;phase=stroke.step(t);captures+=1
        if t>=stroke.glide && origin==nil {origin=point}
        if let first=origin {
            current=course.visibleStar(measured:stroke.input(point,from:first),fraction:Double(phase))
        }
        update?(self,false)
    }
    private func advance(_ movement:ArmPerformance)->ArmRoute?{
        guard let first=origin,let last=movement.normalized.last,
              movement.records.count>=8,(movement.errorMM ?? 100)<3,movement.maxMM<=8,
              let proposal=next else {reason="这一笔的实测位置不够稳定";return nil}
        let observed=stroke.input(last,from:first)
        peakMismatch=max(peakMismatch,(observed-proposal.command).starLength)
        peakError=max(peakError,movement.maxMM)
        guard course.accept(id:proposal.id,actual:observed) else{reason="这一笔没有形成可靠的反馈";return nil}
        next=nil;current=course.star
        if course.reached {targetPrediction=nil;update?(self,true);return nil}
        guard let decision=course.plan() else{reason=course.attempts>=StarCourse.budget ? "这一轮先休息一下，下次可以接着练":"暂时选不出下一笔";update?(self,true);return nil}
        next=decision;targetPrediction=course.predicted
        stroke=StarStroke(decision,left:left,previous:stroke.end);origin=nil;phase=0
        update?(self,true)
        return stroke.route
    }
    private func finish(_ movement:ArmPerformance){
        guard !finished else{return}
        finished=true
        if course.mind.pending != nil {_=course.cancel()}
        current=course.star;targetPrediction=nil;next=nil
        successful=movement.successful && course.reached && reason.isEmpty
        if !movement.successful {reason=movement.reason}
        let callback=didFinish
        didFinish=nil;update=nil
        callback?(self)
    }
    func cancel(){motion.cancel()}
}
