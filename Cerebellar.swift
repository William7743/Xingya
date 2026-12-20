import SceneKit
import Foundation

/// Phase-specific forward prediction of the actual, skinned swinging sole.
/// This compact engineering model learns a clearance disturbance over successive
/// steps and supplies bounded feedforward assistance alongside spinal feedback.
final class CerebellarPredictor {
    enum Mode { case intact, disabled, wrongPhase }

    private static let knots = 5
    private static let maximumCorrection:Float = 0.10
    private let mode:Mode
    private var estimates = Array(repeating:Array(repeating:Float(0),count:knots),count:2)
    private var innovation = Array(repeating:Float(0),count:knots)
    private var weights = Array(repeating:Float(0),count:knots)
    private var halfStep:Float?
    private var lastTime:Float?,lastPhase:Float=0,lastFace:Float=0
    private var collecting=false
    private var supported=true,canLower=true
    private(set) var clearanceCorrection:Float=0
    private(set) var error:Float=0          // measured minus predicted height, metres
    private(set) var trackingError:Float=0  // measured minus intended height, metres
    private(set) var predictedHeight:Float=0
    private(set) var updates=0
    private(set) var unexpectedContact=false

    private struct Prediction {
        let time:Float
        let side:Int
        let swing:Float
        let amplitude:Float
        let target:Float
        let height:Float
    }
    private var pending:Prediction?

    init(mode:Mode = .intact){self.mode=mode}

    /// The input is the freshly computed spinal frame. Never accumulate a
    /// previous correction into this frame's baseline.
    func apply(_ f:inout Frame,manual:Bool,still:Bool=false){
        pending=nil
        clearanceCorrection=0
        error=0
        trackingError=0
        predictedHeight=0
        unexpectedContact=false
        let elapsed=lastTime.map{f.t-$0} ?? 0,delta=f.stride-lastPhase
        let continuous=elapsed>0 && elapsed<=0.20 && delta>0.00001 && delta<Float.pi &&
            abs(f.face-lastFace)<0.17
        lastTime=f.t;lastPhase=f.stride;lastFace=f.face
        guard f.t.isFinite,f.stride.isFinite,f.clearanceGain.isFinite,
              f.speed.isFinite,continuous,!manual,!still,
              f.sleep<0.15,abs(f.speed)>0.15,abs(f["jump"])<0.005,
              abs(f["squat"])<0.05,
              ["lhip","rhip","lhipout","rhipout","lknee","rknee","lheel","rheel"].allSatisfy({abs(f[$0])<0.015})
        else {
            halfStep=nil;collecting=false;clearSamples()
            // Preserve adaptation over short pauses and gradually forget it.
            let decay=exp(-clamp(elapsed,0,0.20)/40)
            for i in estimates.indices {for j in estimates[i].indices {estimates[i][j]*=decay}}
            return
        }
        let half=floor(f.stride/Float.pi)
        let swing=clamp(f.stride/Float.pi-half,0,1)
        let even=half.truncatingRemainder(dividingBy:2)==0
        let side=even ? 1:0  // BodyMap R=0, L=1; L swings during the first half.
        if let previous=halfStep,half != previous {
            if half==previous+1,collecting {finishStep(side:1-side)}
            else {clearSamples()}
            collecting=true
        }
        halfStep=half
        // The first observed partial swing after a restart is excluded.
        guard collecting else {return}
        let amplitude=(0.045+0.042*clamp(abs(f.speed),0,1))*pow(sin(Float.pi*swing),2)
        let baseline=f.clearanceGain
        let disturbance=interpolate(estimates[side],swing)
        let correctionSide=mode == .wrongPhase ? 1-side:side
        let anticipatory = -interpolate(estimates[correctionSide],swing)
        if mode != .disabled,supported {
            let bounded=clamp(anticipatory,canLower ? -Self.maximumCorrection:0,Self.maximumCorrection)
            let actualGain=clamp(baseline+bounded,0.90,1.25)
            clearanceCorrection=actualGain-baseline
            f.clearanceGain=actualGain
        }
        predictedHeight=amplitude*(baseline+clearanceCorrection+disturbance)
        pending=Prediction(time:f.t,side:side,swing:swing,amplitude:amplitude,
                           target:amplitude*baseline,height:predictedHeight)
    }

    /// After IK, derive the prediction error from the real sole contact sensor.
    /// Commit observations only after completing the swing, so a new error can
    /// influence a later step but cannot retroactively correct its own pose.
    func observe(_ body:Avatar,_ f:Frame,_ balance:PosturalBalance){
        supported=balance.contactCount>0
        canLower=supported && balance.instability<0.85
        guard let p=pending,p.time==f.t else{return}
        pending=nil
        let actual=body.soleHeight[p.side],stance=body.soleHeight[1-p.side]
        guard actual.isFinite,stance.isFinite else {return}
        error=actual-p.height
        trackingError=actual-p.target
        unexpectedContact=p.target>0.018 && actual<0.003
        // Near contact, tiny heights make gain estimation ill-conditioned.
        // Never train from an unsupported stance foot or a commanded jump.
        guard p.amplitude>0.018,stance<0.009 else{return}
        let normalized=clamp(error/p.amplitude,-0.18,0.18)
        let position=knotPosition(p.swing)
        let low=Int(floor(position)),high=min(low+1,Self.knots-1),fraction=position-Float(low)
        innovation[low]+=normalized*(1-fraction)
        weights[low]+=1-fraction
        innovation[high]+=normalized*fraction
        weights[high]+=fraction
    }

    private func finishStep(side:Int){
        var changed=false
        for j in 0..<Self.knots where weights[j]>0.4 {
            // The forward model learns the residual attributable to an external
            // gait disturbance. Known applied assistance is in the prediction.
            estimates[side][j]=clamp(estimates[side][j]+0.52*innovation[j]/weights[j],
                                     -Self.maximumCorrection,Self.maximumCorrection)
            changed=true
        }
        if changed {updates+=1}
        clearSamples()
    }

    private func clearSamples(){
        for j in innovation.indices {innovation[j]=0;weights[j]=0}
    }

    private func knotPosition(_ swing:Float)->Float{
        clamp((swing-0.14)/0.72*Float(Self.knots-1),0,Float(Self.knots-1))
    }

    private func interpolate(_ row:[Float],_ swing:Float)->Float{
        let p=knotPosition(swing),i=Int(floor(p)),j=min(i+1,Self.knots-1),u=p-Float(i)
        return row[i]*(1-u)+row[j]*u
    }

    private func clamp(_ x:Float,_ a:Float,_ b:Float)->Float{max(a,min(b,x))}
}
