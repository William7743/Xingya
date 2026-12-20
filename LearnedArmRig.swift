import Foundation
import SceneKit
import simd

/// Direct, bounded local joint commands, without using any endpoint solver.
/// All positions returned by this adapter are shoulder-relative meters,
/// mirrored so +x means the anatomical arm's own side, +y up, +z forward.
enum LearnedArmRig {
    static let midpoint=SIMD4<Float>(0.73,0.10,0.0,1.16)
    static let halfRange=SIMD4<Float>(0.58,0.50,0.65,0.67)
    static let tipOffset=V(0,-0.0205,0)
    private static let identity=simd_quatf(angle:0,axis:V(1,0,0))

    private static func reflection(_ value:V,_ sign:Float)->V {V(value.x*sign,value.y,value.z)}
    private static func reflection(_ q:simd_quatf,_ sign:Float)->simd_quatf {
        simd_quatf(ix:q.imag.x,iy:sign*q.imag.y,iz:sign*q.imag.z,r:q.real)
    }
    static func angles(_ normalized:SIMD4<Float>)->SIMD4<Float> {
        midpoint+halfRange*simd_clamp(normalized,SIMD4(repeating:-1),SIMD4(repeating:1))
    }
    @discardableResult static func apply(_ body:Avatar,hand:Int,normalized:SIMD4<Float>)->Bool {
        guard (0...1).contains(hand),normalized.indices.allSatisfy({ normalized[$0].isFinite && abs(normalized[$0])<=1.0001 }) else{return false}
        let sign:Float=hand==0 ? -1:1,p=BodyMap.prefixes[hand]
        let q=angles(normalized)
        let upper=simd_normalize(reflection(body.rest(p+"elbow")-body.rest(p+"shoulder"),sign))
        // A fixed anatomical elbow hinge perpendicular to upper arm and anterior
        // direction. This defines an actuator, not a desired hand position.
        let hinge=simd_normalize(simd_cross(upper,V(0,0,1)))
        let shoulder=simd_quatf(angle:q.y,axis:V(0,0,1))
            * simd_quatf(angle:-q.x,axis:V(1,0,0))
            * simd_quatf(angle:q.z,axis:upper)
        let elbow=simd_quatf(angle:q.w,axis:hinge)
        body[p+"shoulder"].simdOrientation=reflection(shoulder,sign)
        body[p+"elbow"].simdOrientation=reflection(elbow,sign)
        body[p+"radius"].simdOrientation=identity
        body[p+"wrist"].simdOrientation=identity
        body.hands[hand].pose(fist:0,digits:[0.18,-0.98,0.50,0.56,0.60],splay:0.035)
        return true
    }
    static func tip(_ body:Avatar,hand:Int)->V {
        let sign:Float=hand==0 ? -1:1,p=BodyMap.prefixes[hand]
        let node=body.hands[hand].joints[p+"index.dip"]!
        let scapula=body[p+"scapula"]
        let shoulder=body[p+"shoulder"].simdPosition
        return reflection(node.simdConvertPosition(tipOffset,to:scapula)-shoulder,sign)
    }
    static func target(_ body:Avatar,hand:Int,torsoPoint:V)->V {
        let sign:Float=hand==0 ? -1:1,p=BodyMap.prefixes[hand]
        let scapula=body[p+"scapula"]
        return reflection(scapula.simdConvertPosition(torsoPoint,from:body.torso)-body[p+"shoulder"].simdPosition,sign)
    }
    static func torsoPoint(_ body:Avatar,hand:Int,local:V)->V {
        let sign:Float=hand==0 ? -1:1,p=BodyMap.prefixes[hand]
        let scapula=body[p+"scapula"]
        return scapula.simdConvertPosition(reflection(local,sign)+body[p+"shoulder"].simdPosition,to:body.torso)
    }
    struct Clearance {
        let head:Float,torso:Float,otherArm:Float
        var safe:Bool {head<=0.006 && torso<=0.012 && otherArm<=0.010}
    }
    /// Conservative skeletal capsule/ellipsoid proxy, with a slight allowance
    /// for natural shoulder adjacency. No analytic endpoint target is used.
    static func clearance(_ body:Avatar,hand:Int)->Clearance {
        let p=BodyMap.prefixes[hand],other=BodyMap.prefixes[1-hand]
        let shoulder=body[p+"shoulder"].simdConvertPosition(.zero,to:body.pose)
        let elbow=body[p+"elbow"].simdConvertPosition(.zero,to:body.pose)
        let wrist=body[p+"wrist"].simdConvertPosition(.zero,to:body.pose)
        let oElbow=body[other+"elbow"].simdConvertPosition(.zero,to:body.pose)
        let oWrist=body[other+"wrist"].simdConvertPosition(.zero,to:body.pose)
        let currentTip=body.hands[hand].joints[p+"index.dip"]!.simdConvertPosition(tipOffset,to:body.pose)
        var headDepth:Float=0,torsoDepth:Float=0,otherDepth:Float=0
        func inspect(_ point:V){
            let h=body["head"].simdConvertPosition(point,from:body.pose)-V(0,0.064,-0.004)
            let headDistance=simd_length(h/V(0.118,0.130,0.108))
            headDepth=max(headDepth,max(0,1-headDistance)*0.108)
            let chest=body.torso.simdConvertPosition(point,from:body.pose)
            if chest.y > -0.36 && chest.y < 0.16 {
                let bodyDistance=simd_length(SIMD2(chest.x/0.167,(chest.z-0.006)/0.123))
                torsoDepth=max(torsoDepth,max(0,1-bodyDistance)*0.123)
            }
            for u:Float in [0.0,0.25,0.5,0.75,1.0] {
                otherDepth=max(otherDepth,max(0,0.045-simd_length(point-(oElbow+(oWrist-oElbow)*u))))
            }
        }
        for u:Float in [0.55,0.75,0.90] {inspect(shoulder+(elbow-shoulder)*u)}
        for u:Float in [0,0.2,0.4,0.6,0.8,1] {inspect(elbow+(wrist-elbow)*u)}
        inspect(body[p+"wrist"].simdConvertPosition(V(0,-0.048,0.0145),to:body.pose));inspect(currentTip)
        for name in ["thumb.ip","middle.dip","ring.dip","little.dip"] {
            if let n=body.hands[hand].joints[p+name]{inspect(n.simdConvertPosition(V(0,-0.017,0),to:body.pose))}
        }
        return Clearance(head:headDepth,torso:torsoDepth,otherArm:otherDepth)
    }
}
