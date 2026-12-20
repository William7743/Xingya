import Foundation
import simd

/// Conservative low-rate lead. No prediction at mouse-like rates, until
/// repeated compatible samples, or during uncertain/reacquired motion.
final class ReachPredictorV2 {
    typealias Point=SIMD2<Float>
    enum Mode:String,CaseIterable {case hold,constantVelocity,frozen,adaptive}
    struct Output {
        let point:Point
        let observed:Point
        let age:Float
        let fresh:Bool
    }
    let mode:Mode
    private(set) var confidence:Float=0
    private(set) var learningSteps=0
    private(set) var learnedGain:Float=0.82
    private(set) var stableIntervals=0
    private var position=Point.zero,velocity=Point.zero,priorMeasured=Point.zero
    private var stamp:Double?,arrival:Double?
    private var interval:Float=0.1
    private var validPrior=false

    // v1 replay format compatibility: stationary share and velocity share.
    var weights:[Float] {
        let fraction:Float=mode == .adaptive ? learnedGain:mode == .frozen ? 0.82:mode == .hold ? 0:1
        return [1-fraction,0,fraction,0]
    }

    init(mode:Mode = .adaptive){self.mode=mode}
    func reset(){
        position = .zero;velocity = .zero;priorMeasured = .zero
        stamp=nil;arrival=nil;interval=0.1;validPrior=false
        stableIntervals=0;confidence=0;learnedGain=0.82;learningSteps=0
    }
    @discardableResult func observe(_ value:Point,sampleTime:Double,receivedAt:Double)->Bool {
        guard value.x.isFinite,value.y.isFinite,sampleTime.isFinite,receivedAt.isFinite,
              receivedAt>=sampleTime,receivedAt-sampleTime<=0.55 else{return false}
        let next=bounded(value)
        guard let previous=stamp else{
            position=next;stamp=sampleTime;arrival=receivedAt;return true
        }
        let gap=sampleTime-previous
        guard gap>0 else{return false}
        if gap>0.22 {
            // Reacquisition begins with the actual observed position.
            position=next;stamp=sampleTime;arrival=receivedAt
            stableIntervals=0;confidence=0;validPrior=false
            velocity = .zero;priorMeasured = .zero;learnedGain=0.82
            return true
        }
        let dt=Float(max(gap,0.004)),motion=next-position
        let measured=motion/dt,speed=simd_length(measured),oldSpeed=simd_length(priorMeasured)
        let lowRate=dt>=0.068 && dt<=0.18
        let usefulSpeed=speed>=0.24 && speed<=1.65
        let directional=validPrior && oldSpeed>=0.24 &&
            simd_dot(measured,priorMeasured)>=0.965*max(0.0001,oldSpeed*speed)
        let speedConsistent=validPrior && max(speed,oldSpeed)<=1.28*max(0.001,min(speed,oldSpeed))
        let innovation=simd_length(motion-priorMeasured*dt)
        let predictable=innovation<=0.014+0.18*simd_length(motion)
        if lowRate && usefulSpeed && directional && speedConsistent && predictable {
            stableIntervals+=1
            velocity+=(measured-velocity)*0.55
            confidence=clamp(Float(stableIntervals-2)/4,0,1)
            if mode == .adaptive {
                // Project the next observed displacement onto the previous
                // constant-velocity prediction. Learn persistence only on
                // stable intervals, with no amplification above 1.
                let previousDisplacement=priorMeasured*dt
                let observedGain=simd_dot(motion,previousDisplacement) /
                    max(0.0001,simd_length_squared(previousDisplacement))
                let target=clamp(observedGain,0.65,1)
                learnedGain=clamp(learnedGain+(target-learnedGain)*(1-exp(-dt/0.65)),0.65,1)
                learningSteps+=1
            }
        }else {
            stableIntervals=0;confidence=0
            velocity=usefulSpeed ? measured:.zero
        }
        validPrior=lowRate && usefulSpeed
        priorMeasured=validPrior ? measured:.zero
        interval=lowRate ? dt:interval
        position=next;stamp=sampleTime;arrival=receivedAt
        return true
    }
    func predict(at now:Double)->Output? {
        guard let stamp,let arrival,now.isFinite,now>=stamp,now>=arrival else{return nil}
        let age=Float(now-stamp),fresh=age<0.30
        guard mode != .hold,fresh,confidence>0,validPrior else{
            return Output(point:position,observed:position,age:age,fresh:fresh)
        }
        // Wait for new measurements: normal packet spacing is untouched.
        // Fade a small lead away only when a sample is becoming overdue.
        let sinceReceipt=Float(now-arrival)
        let fade=clamp((1.65*interval-sinceReceipt)/(0.45*interval),0,1)
        let horizon=min(0.115,age+0.018)
        let scale:Float=mode == .adaptive ? learnedGain:mode == .frozen ? 0.82:1
        let offset=cap(velocity*horizon*confidence*fade*scale,0.065)
        let result=bounded(position+offset)
        return Output(point:result,observed:position,age:age,fresh:fresh)
    }
    private func clamp(_ x:Float,_ a:Float,_ b:Float)->Float{max(a,min(b,x))}
    private func bounded(_ p:Point)->Point{Point(clamp(p.x,-1,1),clamp(p.y,-1,1))}
    private func cap(_ p:Point,_ maximum:Float)->Point {
        p*min(1,maximum/max(simd_length(p),0.000001))
    }
}
