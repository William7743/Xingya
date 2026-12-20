import Cocoa
import SceneKit
import simd

/// Two-arm playback. Keep the time series numerically separate from a text
/// score so a demonstration cannot carry executable instructions or camera data.
final class ArmDemonstration {
    private static let entranceRate:Float=2.5
    private static let exitRate:Float=2.3
    private static let entranceTime:Double=0.40
    private(set) var playing=false
    private var source:ImitationClip?
    private var origin:G=0
    private var left:ImitationArmAngles?,right:ImitationArmAngles?
    private var strength:Float=0
    private var previewed:G = -100
    private var preview:ImitationPose?
    private var fade:Float=0
    private var previous:[Plan?]=[nil,nil]
    var active:Bool {playing || preview != nil || strength>0.0001}

    private struct Geometry {
        let shoulder,elbow,wrist:V
        let upper,forearm:Float
        let head:simd_float4x4
        let sign:Float
        init(_ side:Int,_ a:Avatar){
            let p=BodyMap.prefixes[side]
            shoulder=a[p+"shoulder"].simdConvertPosition(.zero,to:a.torso)
            elbow=a[p+"elbow"].simdConvertPosition(.zero,to:a.torso)
            wrist=a[p+"wrist"].simdConvertPosition(.zero,to:a.torso)
            upper=simd_length(a.rest(p+"elbow")-a.rest(p+"shoulder"))
            forearm=simd_length(a.rest(p+"wrist")-a.rest(p+"elbow"))
            head=a["head"].simdWorldTransform.inverse*a.torso.simdWorldTransform
            sign=side==0 ? -1:1
        }
    }
    private struct Plan {
        let upperDepth,forearmDepth:Float
        let applied:ImitationIKTarget
        var predictedElbow:V {applied.elbow}
        var predictedWrist:V {applied.wrist}
    }
    private static func unit(_ v:V,_ fallback:V)->V{
        simd_length_squared(v)>0.0000001 ? simd_normalize(v):simd_normalize(fallback)
    }
    private static func spherical(_ a:V,_ b:V,_ q:Float,_ sign:Float)->V{
        let dot=limit(simd_dot(a,b),-1,1)
        if dot>0.9995{return unit(a+(b-a)*q,a)}
        let angle=acos(dot)
        var tangent=b-a*dot
        // The almost-antipodal case needs a stable mirror-symmetric plane.
        if simd_length_squared(tangent)<0.00001 {
            let forward=V(0,0,1)
            tangent=forward-a*simd_dot(forward,a)
            if simd_length_squared(tangent)<0.00001 {
                let outward=V(sign,0,0);tangent=outward-a*simd_dot(outward,a)
            }
        }
        return unit(a*cos(angle*q)+unit(tangent,V(sign,0,0))*sin(angle*q),a)
    }
    /// Blend bone directions, maintaining both lengths before calling the
    /// existing IK at full strength. Cartesian wrist blending can pass near
    /// the shoulder singularity when entering or leaving an overhead pose.
    private static func predict(_ target:ImitationIKTarget,_ g:Geometry,_ blend:Float)->ImitationIKTarget{
        let q=limit(blend,0,1)
        if q>=0.9999{return target}
        let a0=unit(g.elbow-g.shoulder,V(g.sign,-1,0))
        let b0=unit(g.wrist-g.elbow,a0)
        let a1=unit(target.elbow-g.shoulder,a0)
        let b1=unit(target.wrist-target.elbow,b0)
        let upper=spherical(a0,a1,q,g.sign)
        var forearm=spherical(b0,b1,q,g.sign)
        let dot=limit(simd_dot(upper,forearm),-1,1)
        let angle=acos(dot)
        let longest=g.upper+g.forearm-0.002
        let minimum=acos(limit((longest*longest-g.upper*g.upper-g.forearm*g.forearm)/(2*g.upper*g.forearm),-1,1))
        let flexion=limit(angle,minimum,2.48)
        if abs(flexion-angle)>0.0001{
            var tangent=forearm-upper*dot
            if simd_length_squared(tangent)<0.00001{let f=V(0,0,1);tangent=f-upper*simd_dot(f,upper)}
            forearm=upper*cos(flexion)+unit(tangent,V(g.sign,0,0))*sin(flexion)
        }
        let elbow=g.shoulder+upper*g.upper,wrist=elbow+forearm*g.forearm
        let ray=unit(wrist-g.shoulder,upper)
        let pole=unit(elbow-g.shoulder-ray*simd_dot(elbow-g.shoulder,ray),V(g.sign,0,0))
        return ImitationIKTarget(elbow:elbow,wrist:wrist,pole:pole,flexion:flexion)
    }
    /// Same torso/head ellipsoids as GoalSolver, with a small forward margin.
    /// Exclude proximal shoulder attachments and check the palm continuation.
    private static func clear(_ elbow:V,_ wrist:V,_ g:Geometry,margin:Float)->Bool{
        func point(_ p:V)->Bool{
            if p.y > -0.37 && p.y < 0.19 {
                let radius=simd_length(SIMD2<Float>(p.x/(0.185+margin),(p.z-0.006)/(0.137+margin)))
                if radius<0.995{return false}
            }
            let q=g.head*SIMD4<Float>(p,1)
            let local=V(q.x,q.y-0.064,q.z)
            return simd_length(local/V(0.123+margin,0.145+margin,0.152+margin))>=0.995
        }
        for t in [0.58,0.72,0.86,1] as [Float] where !point(g.shoulder+(elbow-g.shoulder)*t){return false}
        for t in [0.18,0.36,0.54,0.72,0.90,1] as [Float] where !point(elbow+(wrist-elbow)*t){return false}
        let tip=wrist+unit(wrist-elbow,V(0,-1,0))*0.055
        return point(tip)
    }
    private static func plan(_ side:Int,_ data:ImitationArmAngles,_ body:Avatar,blend:Float=1,previous:Plan?=nil)->Plan?{
        let g=Geometry(side,body)
        let arm:ImitationSide=side==0 ? .right:.left
        func make(_ u:Float,_ l:Float)->Plan?{
            guard let target=data.target(side:arm,shoulder:g.shoulder,upperLength:g.upper,forearmLength:g.forearm,upperForward:u,forearmForward:l),
                  clear(target.elbow,target.wrist,g,margin:0.010) else{return nil}
            let p=predict(target,g,blend)
            guard clear(p.elbow,p.wrist,g,margin:0) else{return nil}
            return Plan(upperDepth:u,forearmDepth:l,applied:p)
        }
        if previous == nil,let neutral=make(0,0){return neutral}
        let oldU=previous?.upperDepth ?? 0, oldL=previous?.forearmDepth ?? 0
        // Gentle changes around the previous depth precede wider search.
        // The cost rewards projection fidelity and inter-frame continuity.
        let coarse:[Float]=[0,0.20,0.36,0.52,0.68,0.84,1.0,1.18,1.37,1.55]
        func options(_ old:Float)->[Float]{
            [limit(old-0.08,0,1.55),old,limit(old+0.08,0,1.55)]+coarse
        }
        var best:Plan?, minimum=Float.infinity
        for u in options(oldU){for l in options(oldL){
            let du=u-oldU,dl=l-oldL
            var cost=0.42*(u*u+l*l)+1.8*(du*du+dl*dl)
            if cost>=minimum{continue}
            guard let p=make(u,l) else{continue}
            if let old=previous{
                cost+=12*simd_length_squared(p.predictedWrist-old.predictedWrist)+7*simd_length_squared(p.predictedElbow-old.predictedElbow)
            }
            if cost<minimum{minimum=cost;best=p}
        }}
        return best
    }
    static func valid(_ pose:ImitationPose,_ body:Avatar)->Bool{
        pose.valid && plan(0,pose.right,body) != nil && plan(1,pose.left,body) != nil
    }
    static func valid(_ clip:ImitationClip,_ body:Avatar)->Bool{
        guard clip.valid,let first=clip.keyframes.first?.pose,let last=clip.keyframes.last?.pose else{return false}
        let count=Int(ceil(clip.duration*60))
        var prior:[Plan?]=[nil,nil]
        func check(_ sample:ImitationPose,_ blend:Float)->Bool{
            guard let r=plan(0,sample.right,body,blend:blend,previous:prior[0]),
                  let l=plan(1,sample.left,body,blend:blend,previous:prior[1]) else{return false}
            for (side,p) in [(0,r),(1,l)] {
                if let old=prior[side],max(simd_length(p.predictedWrist-old.predictedWrist),simd_length(p.predictedElbow-old.predictedElbow))>0.090{return false}
                prior[side]=p
            }
            return true
        }
        // A demonstration may begin or end overhead. Rehearse the same eased
        // entrance and exit used at runtime, rather than only its full poses.
        for i in 1...Int(ceil(60/entranceRate)) where !check(first,ease(min(1,Float(i)*entranceRate/60))){return false}
        for i in 0...count {
            guard let sample=clip.sample(at:min(Double(i)/60,clip.duration)),check(sample,1) else{return false}
        }
        for i in 1...Int(ceil(60/exitRate)) where !check(last,ease(max(0,1-Float(i)*exitRate/60))){return false}
        return true
    }
    @discardableResult func play(_ clip:ImitationClip,on body:Avatar,at t:G)->Bool{
        guard Self.valid(clip,body) else{return false}
        stop();source=clip;origin=t;playing=true;return true
    }
    func follow(_ pose:ImitationPose,_ time:G){
        guard pose.valid && !playing else{return}
        preview=pose;previewed=time
    }
    func stop(){
        playing=false;source=nil;preview=nil;strength=0;fade=0;left=nil;right=nil;previous=[nil,nil]
    }
    func relax(){preview=nil;playing=false;source=nil}
    func advance(_ t:G,_ dt:Float){
        if let sample=source {
            let elapsed=Double(t-origin)
            if elapsed>sample.duration+Self.entranceTime {relax()}
            else {
                preview=sample.sample(at:min(sample.duration,max(0,elapsed-Self.entranceTime)))
                previewed=t
            }
        }else if t-previewed>0.45 {preview=nil}
        if let pose=preview {
            let blend=1-exp(-min(0.060,max(0,dt))*(playing ? 38:18))
            left=left?.interpolated(to:pose.left,fraction:blend) ?? pose.left
            right=right?.interpolated(to:pose.right,fraction:blend) ?? pose.right
            fade=min(1,fade+dt*Self.entranceRate)
            strength=ease(max(0,fade))
        }else {
            // Mirror the smooth entrance when dropping a taught pose. An
            // exponential first step could snap an overhead hand down fast.
            fade=max(0,fade-max(0,dt)*Self.exitRate)
            strength=ease(fade)
            if fade<=0.0001 {stop()}
        }
    }
    func apply(_ body:Avatar){
        guard strength>0,let left=left,let right=right,
              let r=Self.plan(0,right,body,blend:strength,previous:previous[0]),
              let l=Self.plan(1,left,body,blend:strength,previous:previous[1]) else{return}
        previous=[r,l]
        for (side,plan) in [(0,r),(1,l)] {
            let arm=plan.applied
            // Vision doesn't resolve palm normals. Continue the forearm's
            // direction and keep the palm gently forward in the torso frame.
            let y=simd_normalize(arm.elbow-arm.wrist)
            var x=simd_cross(y,V(0,0,1))
            if simd_length_squared(x)<0.01 {x=simd_cross(y,V(0,1,0))}
            x=simd_normalize(x)
            let z=simd_normalize(simd_cross(x,y))
            let q=simd_normalize(simd_quatf(simd_float3x3(columns:(x,y,z))))
            let name=BodyMap.prefixes[side]
            let original=body.torso.simdWorldOrientation.inverse*body[name+"wrist"].simdWorldOrientation
            let oldElbow=body[name+"elbow"].simdConvertPosition(.zero,to:body.torso)
            let oldWrist=body[name+"wrist"].simdConvertPosition(.zero,to:body.torso)
            let oldForearm=Self.unit(oldWrist-oldElbow,-y)
            // Transport the neutral wrist orientation with the new forearm;
            // do not leave the hand behind while fading an elevated arm.
            let transported=simd_quatf(from:oldForearm,to:-y)*original
            _=body.solveHand(side,arm.wrist,simd_slerp(transported,q,strength),.zero,arm.pole,1)
        }
    }
}

/// The last demonstration stays transient unless the user explicitly asks
/// to remember it. There is a single, replaceable local slot.
final class DemonstrationMemory {
    private let file:URL
    private(set) var current:ImitationClip?
    private(set) var persisted=false
    init(file:URL){
        self.file=file
        if let info=try? file.resourceValues(forKeys:[.fileSizeKey]),let count=info.fileSize,count<64_000,
           let data=try? Data(contentsOf:file),let clip=ImitationClip.decode(data) {
            current=clip;persisted=true
        }
    }
    @discardableResult func receive(_ clip:ImitationClip)->Bool{
        guard clip.valid else{return false}
        current=clip;persisted=false;return true
    }
    @discardableResult func save()->Bool{
        guard let data=current?.encode() else{return false}
        do {
            let dir=file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try data.write(to:file,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
            persisted=true;return true
        }catch{return false}
    }
    @discardableResult func forget()->Bool{
        current=nil;persisted=false
        if !FileManager.default.fileExists(atPath:file.path){return true}
        do{try FileManager.default.removeItem(at:file);return true}catch{return false}
    }
}
