import Foundation
import simd

/// A polar glyph is a visualization of numerical activity, with intentionally
/// legible curvature limits. This is not a reconstruction of mental imagery.
struct NeuralOrnament {
    let path:[SIMD2<Float>]
    let petals:Int
    let angle:Float
    let usedFly:Bool
    init?(rates:[Float],drive:NeuralDrive,flyDirection:Float?,wingDifference:Float){
        guard rates.count==95,rates.allSatisfy({$0.isFinite && $0>=0}),let peak=rates.max(),peak>0.0001,
              [drive.gaze,drive.affinity,drive.hold,drive.movement,drive.brake,wingDifference,flyDirection ?? 0].allSatisfy(\.isFinite) else{return nil}
        let hz=rates.map{log1p(min(200,$0))},avg=hz.reduce(0,+)/Float(rates.count)
        let power=hz.reduce(Float(0)){partial,w in partial+(w-avg)*(w-avg)}
        let mag=max(0.15,sqrt(power*Float(rates.count)/2))
        func component(_ index:Float)->SIMD2<Float>{
            var result=SIMD2<Float>.zero
            for i in hz.indices {
                let angle=2*Float.pi*Float(i)*index/Float(hz.count)
                result+=SIMD2(cos(angle),sin(angle))*(hz[i]-avg)
            }
            return result/mag
        }
        // Each of the 95 measured rates affects the continuous outline. A
        // bounded motor-state readout sets petal count. No random file seed.
        let first=component(1),form=component(3),fine=component(5),twist=component(9)
        let energy=limit(0.43*drive.movement+0.24*drive.hold+0.16*drive.affinity+0.17*limit(0.5+form.y*2,0,1),0,1)
        let n=3+Int((3*energy).rounded())
        petals=n
        usedFly=flyDirection != nil
        let orient=limit(0.65*drive.gaze+0.22*(flyDirection ?? 0)+0.13*wingDifference,-1,1)
        let tilt=Float.pi/2+0.62*orient+0.33*atan2(first.y,first.x+0.035)
        angle=tilt
        let depth=limit(0.22+0.16*drive.affinity+0.24*form.x,0.18,0.38)
        let secondary=limit(0.08+0.21*twist.y,0.025,0.15)
        let phase=atan2(fine.y,fine.x+0.006)
        var points=[SIMD2<Float>]()
        for i in 0...180 {
            let t=2*Float.pi*Float(i)/180
            let w=t*Float(n)
            let ripple=secondary*cos(Float(n-1)*t+phase)
            let radius=0.82+depth*cos(w)+ripple+0.057*sin(2*t+twist.x*5)
            let phi=t+tilt+limit(0.038+0.22*twist.x,-0.068,0.076)*sin(w)
            points.append(SIMD2(cos(phi),sin(phi))*radius)
        }
        points[points.count-1]=points[0];path=points
    }
}

final class StarMotion {
    private enum Phase {case ready,writing,ending,fade,done}
    private var phase=Phase.ready
    private let arm:LiveReachController,pen:AirPen,light:AirInk
    let side:LiveReachHand
    let title:String
    private var clock:Double=0,stageTime:Double=0,limitUntil:Double=0
    private let span:Float=0.177
    private var mark:Int?,previous:Int?
    private var planned=V.zero
    private var fastForward:Float=0.035
    private var plannedVelocity=SIMD2<Float>.zero
    private var qualitySum:Double=0
    private(set) var peakError:Float=0,inkSamples=0,strokes=0,finished=false
    private(set) var errorMM:Float=0
    private(set) var writing=false
    var rmsMM:Double {sqrt(qualitySum/Double(max(1,inkSamples)))}
    var duration:Double {pen.duration}
    var nominal:V {planned}
    var currentStroke:Int? {mark}
    var time:Double {clock}
    var usePrediction=true
    init(_ pen:AirPen,side:LiveReachHand,title:String,arm:LiveReachController,ink:AirInk){
        self.pen=pen;self.arm=arm;self.light=ink;self.side=side;self.title=title
        self.limitUntil=min(70,pen.duration*1.7+4.8)
        light.clear()
        let first=pen.sample(0).point
        planned=position(first);arm.start(hand:side,target:normalized(first))
    }
    private func position(_ value:SIMD2<Float>)->V {
        V(side.outward*0.132+span*value.x,0.055+span*value.y,0.37)
    }
    private func normalized(_ value:SIMD2<Float>)->SIMD2<Float>{
        let v=position(value)
        return SIMD2(v.x/(v.x*side.outward>=0 ? 0.42:0.18),(v.y-0.055)/0.24)
    }
    private func change(_ p:Phase){phase=p;stageTime=0}
    private func close(){light.clear();finished=true;writing=false;mark=nil;phase = .done}
    func cancel(){close()}
    func advance(_ dt:Float) {
        guard dt.isFinite && dt>0,!finished else{return}
        let h=Double(min(dt,0.05));stageTime+=h;limitUntil-=h
        if limitUntil<=0 {arm.stop();close();return}
        switch phase{
        case .ready:
            if arm.following && simd_distance(arm.reached,planned)<0.005 {change(.writing)}
            else if stageTime>2.3 {arm.stop();close()}
        case .writing:
            // The target is known in advance. If a corner momentarily
            // outruns the wrist, reduce the path clock until the tip arrives.
            let gap=simd_distance(arm.reached,planned)
            let speed=Double(limit(1-(gap-0.009)*23,0.26,1))
            let step=min(h*speed,1/24)
            clock=min(pen.duration,clock+step)
            let desired=pen.sample(clock)
            let aim=pen.sample(min(pen.duration,clock+(usePrediction ? Double(fastForward):0)))
            let follow=pen.sample(min(pen.duration,clock+0.02))
            plannedVelocity=(follow.point-desired.point)*(span/0.02)
            planned=position(desired.point)
            // Do not lead beyond the pen lift at the end of a contour.
            let penLift=desired.ink && (!aim.ink || aim.stroke != desired.stroke)
            let leadTime=min(pen.duration,clock+(usePrediction ? Double(fastForward):0))
            planned.z-=span*pen.lift(clock)
            arm.update(normalized(penLift ? desired.point:aim.point),lift:penLift ? 0:span*pen.lift(leadTime))
            mark=desired.ink ? desired.stroke:nil
            if clock>=pen.duration {change(.ending)}
        case .ending:
            if stageTime>0.14 {
                writing=false;mark=nil;change(.fade);arm.stop()
            }
        case .fade:
            if stageTime>=2.4 {close()}
        case .done:break
        }
    }
    func observe() {
        guard !finished else{return}
        let pos=arm.reached
        guard pos.x.isFinite,pos.y.isFinite,pos.z.isFinite else{close();arm.stop();return}
        if phase == .fade {
            let opacity=1-limit(Float(stageTime-1.4),0,1)
            light.draw(pos,stroke:nil,opacity:opacity);return
        }
        guard phase == .writing || phase == .ending else{return}
        let diff=planned-pos
        let distance=simd_length(diff)
        errorMM=1000*distance
        // Small, bounded online tracking-delay estimate. Learn only during
        // continuous ink, with useful nonzero target motion, from actual error.
        let speed2=simd_length_squared(plannedVelocity)
        if usePrediction,phase == .writing,mark != nil,mark==previous,speed2>0.025 && speed2<0.55,distance<0.023 {
            let residual=simd_dot(SIMD2<Float>(diff.x,diff.y),plannedVelocity)/speed2
            fastForward=limit(fastForward+0.085*limit(residual,-0.024,0.024),0.006,0.057)
        }
        writing=mark != nil && distance<0.030
        let actual=writing ? mark:nil
        if let actual {
            if actual != previous {strokes+=1}
            inkSamples+=1;peakError=max(peakError,errorMM)
            qualitySum+=Double(errorMM*errorMM)
        }
        previous=actual
        // Geometry comes ONLY from the current transformed end joint. The
        // desired trajectory influences the controller, never the light mesh.
        light.draw(pos,stroke:actual,opacity:1)
    }
}
