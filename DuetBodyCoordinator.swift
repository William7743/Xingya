import Foundation
import simd

/// Bilateral postural coordination for the character's own invented duets.
/// Uses actual previous-frame shoulder-local hand positions, their velocities
/// and the skinned-sole support polygon, plus the current planned direction.
/// The existing leg IK continues to anchor both feet throughout.
final class DuetBodyCoordinator {
    enum Mode {case feedback,analyticFeedback,feedforward,disabled}
    private let mode:Mode
    private var usesFeedback:Bool {mode == .feedback || mode == .analyticFeedback}
    init(mode:Mode = .feedback){self.mode=mode}

    // Independently fitted from 64 new physical skeleton perturbations.
    // Inputs are pelvis lateral metres and normalized trunk bend; columns
    // are measured changes in whole-body COM x,z metres. QA/duetBody/
    // calibration.json records training, independent prediction and control.
    static let responseX=SIMD2<Float>(0.8613646,-0.0005103819)
    static let responseBend=SIMD2<Float>(-0.0018355661,0.086190976)
    private func recover(_ error:SIMD2<Float>)->SIMD2<Float> {
        if mode == .analyticFeedback {
            return SIMD2(limit(0.92*error.x,-0.021,0.021),limit(5.0*error.y,-0.16,0.16))
        }
        let x=Self.responseX,b=Self.responseBend,d=x.x*b.y-x.y*b.x
        let movement=SIMD2((b.y*error.x-b.x*error.y)/d,(-x.y*error.x+x.x*error.y)/d)*0.80
        return SIMD2(limit(movement.x,-0.021,0.021),limit(movement.y,-0.16,0.16))
    }

    private struct Spring {
        var value:Float=0,speed:Float=0
        mutating func step(_ target:Float,dt:Float,omega:Float,rate:Float)->Float {
            let offset=value-target,term=speed+omega*offset,decay=exp(-omega*dt)
            let next=target+(offset+term*dt)*decay
            speed=(speed-omega*term*dt)*decay
            let delta=next-value
            let bounded=limit(delta,-rate*dt,rate*dt)
            value+=bounded
            if abs(delta-bounded)>0.000001 {speed=bounded/dt}
            return value
        }
    }
    private struct HandSense {
        var left:V = .zero,right:V = .zero
        var leftVelocity:V = .zero,rightVelocity:V = .zero
    }
    private var hands:HandSense?
    private var lastTarget:HandSense?
    private var lastCOM:V?,comVelocity=V.zero
    private var neutralCOM:SIMD2<Float>?,referenceLocked=false
    private var desiredOffset=SIMD2<Float>.zero
    private(set) var desiredCOM=V.zero
    private(set) var supportError:Float=0
    private(set) var predictedSupportError:Float=0
    private var correction=SIMD2<Float>.zero
    private var gateTarget:Float=1
    private var readHands=false
    private var hipX=Spring(),hipYaw=Spring(),hipRoll=Spring()
    private var squat=Spring(),lean=Spring(),chest=Spring(),bend=Spring()
    private var tilt=Spring(),yaw=Spring(),nod=Spring(),shrugL=Spring(),shrugR=Spring()
    private var recoveryX=Spring(),recoveryZ=Spring(),gain=Spring(value:1)
    private(set) var supportMargin:Float=0
    private(set) var measuredContactCount=0
    private(set) var observedFrames=0
    private(set) var handFrames=0
    private(set) var safetyGain:Float=1
    private(set) var correctionApplied=SIMD2<Float>.zero
    private(set) var predictedCOM=V.zero
    private(set) var commandedPelvis=V.zero
    private(set) var commandedSquat:Float=0
    private var shownOffsets=[String:Float]()
    var controlOffsets:[String:Float] {shownOffsets}
    private var exitOffsets=[String:Float](),exitPelvis=V.zero,exitTime:Float=0
    private(set) var handoffFinished=true

    /// Capture the last frame's additions, for a higher-priority replacement
    /// that cannot wait for the duet's ordinary one-second withdrawal.
    func beginHandoff(){
        exitOffsets=shownOffsets;exitPelvis=commandedPelvis;exitTime=0
        handoffFinished=simd_length(exitPelvis)<0.00001 && exitOffsets.values.allSatisfy{abs($0)<0.00001}
        readHands=false;desiredOffset = .zero
    }
    /// Explicit new tracks are excluded by the host. Walking preserves
    /// its new speed and stride, while an already displayed standing
    /// posture can decay through the same planted/swinging leg solver.
    /// Jumping, explicit leg poses, sleeping or turning take precedence.
    func releaseInto(_ input:Frame,preserving:Set<String>=[])->Frame {
        guard !handoffFinished else{return input}
        guard input.dt.isFinite,input.dt>0,input.speed.isFinite,abs(input.speed)<=1.35,input.sleep<0.12,
              abs(input["jump"])<0.005,abs(input["turn"])<0.05,abs(input["spin"])<0.05,
              preserving.isDisjoint(with:["jump","turn","spin","squat","lhip","rhip","lhipout","rhipout","lknee","rknee","recline"]) else{
            handoffFinished=true;return input
        }
        exitTime+=limit(input.dt,1/240,0.08)
        let amount=1-ease(exitTime/0.55)
        if amount<=0 {handoffFinished=true;return input}
        var output=input
        output.duetPelvis=exitPelvis*amount
        for (key,v) in exitOffsets where !preserving.contains(key) {
            output.values[key]=limit(input[key]+v*amount,-1,1)
        }
        return output
    }

    /// Called only inside the opted-in TwinFlight, after its own direction
    /// and envelope have been calculated. No locomotion or foot tracks.
    func prepare(_ input:Frame,target:TwinFlight.Target,strength raw:Float,active:Bool)->Frame {
        guard mode != .disabled,raw.isFinite,input.dt.isFinite,input.dt>0,
              abs(input.speed)<0.025,input.sleep<0.12,abs(input["jump"])<0.005,
              abs(input["turn"])<0.05,abs(input["spin"])<0.05 else{
            readHands=false;commandedPelvis = .zero;commandedSquat=0;shownOffsets.removeAll(keepingCapacity:true)
            return input
        }
        let dt=limit(input.dt,1/240,0.08),envelope=limit(raw,0,1)
        readHands=active && envelope>0.90
        guard (target.left.x.isFinite && target.left.y.isFinite && target.left.z.isFinite &&
               target.right.x.isFinite && target.right.y.isFinite && target.right.z.isFinite) else{
            readHands=false;commandedPelvis = .zero;commandedSquat=0;shownOffsets.removeAll(keepingCapacity:true)
            return input
        }
        var command=HandSense(left:target.left,right:target.right)
        if let old=lastTarget {
            let a=1-exp(-dt*9)
            command.leftVelocity=old.leftVelocity+(target.left-old.left)/dt*a-old.leftVelocity*a
            command.rightVelocity=old.rightVelocity+(target.right-old.right)/dt*a-old.rightVelocity*a
        }
        command.leftVelocity=simd_clamp(command.leftVelocity,V(repeating:-2),V(repeating:2))
        command.rightVelocity=simd_clamp(command.rightVelocity,V(repeating:-2),V(repeating:2))
        lastTarget=command
        // The target for the mass center is shared by all test modes and
        // derives from the *same planned hand geometry* before any sensing
        // mix. It is a bounded weight transfer relative to the initially
        // measured supported body, not a fixed absolute body animation.
        let referenceLateral=(target.left.x-target.right.x)*0.5
        let referenceHeight=(target.left.y+target.right.y)*0.5
        let referenceDepth=(target.left.z+target.right.z)*0.5
        let referenceHeightDifference=(target.left.y-target.right.y)*0.5
        let referenceVelocity=limit((command.leftVelocity.x-command.rightVelocity.x)*0.5,-1.6,1.6)
        let referenceSide=limit(1.34*referenceLateral+0.115*referenceVelocity+0.19*referenceHeightDifference,-1,1)
        desiredOffset=SIMD2(0.032*referenceSide,0.017+0.012*referenceDepth-0.006*referenceHeight)*(active ? envelope:0)
        if envelope>0.12 {referenceLocked=true}
        if let sensed=hands,readHands,usesFeedback {
            // Brief, bounded anticipation from real endpoint velocity. The
            // desired trajectory remains the reference when sensing diverges.
            let forecastL=sensed.left+0.095*sensed.leftVelocity,forecastR=sensed.right+0.095*sensed.rightVelocity
            let difference=max(simd_length(forecastL-target.left),simd_length(forecastR-target.right))
            let trust=0.43*limit(1-difference/0.48,0,1)
            command.left=target.left+(forecastL-target.left)*trust
            command.right=target.right+(forecastR-target.right)*trust
            command.leftVelocity+=(sensed.leftVelocity-command.leftVelocity)*trust
            command.rightVelocity+=(sensed.rightVelocity-command.rightVelocity)*trust
        }
        let l=command.left,r=command.right,vl=command.leftVelocity,vr=command.rightVelocity
        let lateral=limit((l.x-r.x)*0.5,-1,1),height=limit((l.y+r.y)*0.5,-1,1)
        let depth=limit((l.z+r.z)*0.5,-1,1),heightDifference=limit((l.y-r.y)*0.5,-1,1)
        let reachDifference=limit((l.z-r.z)*0.5,-1,1)
        let lateralVelocity=limit((vl.x-vr.x)*0.5,-1.6,1.6)
        let verticalVelocity=limit((vl.y+vr.y)*0.5,-1.6,1.6)
        let depthVelocity=limit((vl.z-vr.z)*0.5,-1.6,1.6)
        let side=limit(1.34*lateral+0.115*lateralVelocity+0.19*heightDifference,-1,1)
        let rotation=limit(0.70*side+0.85*reachDifference+0.08*depthVelocity,-1,1)
        let dip=limit(0.095-0.112*height-0.021*verticalVelocity+0.010*abs(lateralVelocity),0.018,0.190)
        let enable:Float=active ? 1:0
        let gate=usesFeedback && active ? gateTarget:1
        safetyGain=limit(gain.step(gate,dt:dt,omega:9,rate:2.5),0.12,1)
        let s=envelope*safetyGain
        let cx=usesFeedback && active ? correction.x:0
        let cz=usesFeedback && active ? correction.y:0
        let xRecovery=recoveryX.step(cx,dt:dt,omega:10,rate:0.065)*envelope
        let zRecovery=recoveryZ.step(cz,dt:dt,omega:10,rate:0.40)*envelope
        correctionApplied=SIMD2(xRecovery,zRecovery)
        // Shoulder, waist, torso and head are coordinated by the hand signal;
        // knee flexion follows the original planted-foot squat IK.
        let x=hipX.step(0.034*side*enable,dt:dt,omega:7,rate:0.09)*s+xRecovery
        let hy=hipYaw.step(0.137*rotation*enable,dt:dt,omega:6,rate:0.30)*s
        let hr=hipRoll.step(-0.062*side*enable,dt:dt,omega:7,rate:0.18)*s
        commandedPelvis=V(limit(x,-0.035,0.035),limit(hy,-0.15,0.15),limit(hr,-0.075,0.075))
        commandedSquat=squat.step(dip*enable,dt:dt,omega:7,rate:0.39)*s
        var frame=input
        frame.duetPelvis=commandedPelvis
        shownOffsets.removeAll(keepingCapacity:true)
        func add(_ key:String,_ amount:Float) {
            frame.values[key]=limit(frame[key]+amount,-1,1)
            shownOffsets[key]=frame[key]-input[key]
        }
        add("squat",commandedSquat)
        add("lean",lean.step((-0.355*side+0.045*heightDifference)*enable,dt:dt,omega:7,rate:0.71)*s)
        add("chest",chest.step((0.44*rotation+0.09*heightDifference)*enable,dt:dt,omega:6,rate:0.88)*s)
        add("bend",bend.step((-0.055-0.070*depth-0.022*height)*enable,dt:dt,omega:7,rate:0.30)*s+zRecovery)
        add("tilt",tilt.step((0.135*side-0.10*heightDifference)*enable,dt:dt,omega:8,rate:0.72)*s)
        add("yaw",yaw.step(0.115*side*enable,dt:dt,omega:8,rate:0.65)*s)
        add("nod",nod.step((-0.155*height+0.032*verticalVelocity)*enable,dt:dt,omega:8,rate:0.64)*s)
        add("lshoulder",shrugL.step(limit(0.07+0.23*l.y+0.036*vl.y,-0.19,0.29)*enable,dt:dt,omega:8,rate:0.72)*s)
        add("rshoulder",shrugR.step(limit(0.07+0.23*r.y+0.036*vr.y,-0.19,0.29)*enable,dt:dt,omega:8,rate:0.72)*s)
        return frame
    }

    /// Post-solve observations from the actual displayed skeleton. No
    /// synthetic targets are observations. Corrections affect the next frame.
    func observe(_ body:Avatar,_ f:Frame,_ balance:PosturalBalance) {
        guard mode != .disabled else{return}
        let dt=limit(f.dt.isFinite ? f.dt:0,1/240,0.08)
        let com=balance.centerOfMass
        guard com.x.isFinite,com.y.isFinite,com.z.isFinite else{
            lastCOM=nil;comVelocity = .zero;gateTarget=0.12;correction = .zero;hands=nil;return
        }
        if let previous=lastCOM {
            let observed=simd_clamp((com-previous)/dt,V(repeating:-0.65),V(repeating:0.65))
            comVelocity+=(observed-comVelocity)*(1-exp(-dt/0.12))
        }
        lastCOM=com;observedFrames+=1
        let forecast=sqrt(limit(com.y,0.45,1.30)/9.81)
        predictedCOM=com+V(comVelocity.x,0,comVelocity.z)*forecast
        measuredContactCount=balance.contactCount
        let polygon=balance.supportPolygon,capture=SIMD2(predictedCOM.x,predictedCOM.z)
        supportMargin=Self.margin(capture,polygon)
        let supported=balance.contactCount==2 && polygon.count>=3 && body.soleHeight.allSatisfy{$0.isFinite && abs($0)<0.007}
        let actual=SIMD2(com.x,com.z)
        if supported {
            if neutralCOM==nil {neutralCOM=actual}
            else if !referenceLocked {neutralCOM!+=(actual-neutralCOM!)*0.24}
            let desired=Self.inset((neutralCOM ?? actual)+desiredOffset,polygon,margin:0.025)
            desiredCOM=V(desired.x,com.y,desired.y)
            supportError=simd_length(desired-actual)
            predictedSupportError=simd_length(desired-capture)
            if usesFeedback {
                // The same foot support geometry also protects the capture
                // point if a disturbance moves it outside the inner margin.
                let boundary=Self.inset(capture,polygon,margin:0.016)-capture
                let tracking=desired-capture
                let length=simd_length(tracking)
                let deadband=max(0,1-0.0015/max(0.000001,length))
                let error=0.52*deadband*tracking+0.85*boundary
                correction=recover(error)
            }
        }else{
            desiredCOM=com;supportError=0;predictedSupportError=0;correction = .zero
        }
        if usesFeedback {
            gateTarget=supported ? limit((supportMargin+0.018)/0.038,0.20,1):0.12
        }
        guard readHands else{hands=nil;return}
        let right=ArmStudyData.area.normalized(LearnedArmRig.tip(body,hand:0))
        let left=ArmStudyData.area.normalized(LearnedArmRig.tip(body,hand:1))
        guard (left.x.isFinite && left.y.isFinite && left.z.isFinite &&
               right.x.isFinite && right.y.isFinite && right.z.isFinite),
              max(abs(left.x),abs(left.y),abs(left.z),abs(right.x),abs(right.y),abs(right.z))<=1.22 else{hands=nil;return}
        var current=HandSense(left:left,right:right)
        if let old=hands {
            let a=1-exp(-dt*10)
            current.leftVelocity=simd_clamp(old.leftVelocity+((left-old.left)/dt-old.leftVelocity)*a,V(repeating:-2),V(repeating:2))
            current.rightVelocity=simd_clamp(old.rightVelocity+((right-old.right)/dt-old.rightVelocity)*a,V(repeating:-2),V(repeating:2))
        }
        hands=current;handFrames+=1
    }
    private static func margin(_ point:SIMD2<Float>,_ polygon:[SIMD2<Float>])->Float {
        guard polygon.count>=3 else{return -0.10}
        var distance=Float.infinity
        for i in polygon.indices {
            let a=polygon[i],b=polygon[(i+1)%polygon.count],edge=b-a
            let n=SIMD2(-edge.y,edge.x)/max(1e-6,simd_length(edge))
            distance=min(distance,simd_dot(point-a,n))
        }
        return distance
    }
    private static func inset(_ point:SIMD2<Float>,_ polygon:[SIMD2<Float>],margin:Float)->SIMD2<Float> {
        var out=point
        for _ in 0..<2 {
            for i in polygon.indices {
                let a=polygon[i],b=polygon[(i+1)%polygon.count],edge=b-a
                let normal=SIMD2(-edge.y,edge.x)/max(1e-6,simd_length(edge))
                let deficit=margin-simd_dot(out-a,normal)
                if deficit>0 {out+=normal*deficit}
            }
        }
        return out
    }
}

extension DuetBodyCoordinator:DuetPosture {}
