import SceneKit
import simd

/// Briefly limits the change from an interrupted hand pose to the next
/// ordinary animation pose. A normal script completion never starts it.
/// This is presentation/motor continuity only; target selection is unchanged.
final class HandInterruptTransition {
    private struct Joint {
        let node:SCNNode,rate:Float
    }
    private struct State {
        var shown:[simd_quatf]
        var raw:[simd_quatf]?
        var elapsed:Float=0
        var path:[V]=[]
        var waypoint=0
        var spatial:Spatial?
        var duration:Float=0.95
    }
    private struct Spatial {
        var wrist:V,rotation:simd_quatf,pole:V
    }
    private unowned let body:Avatar
    private let joints:[[Joint]]
    private var states=[State?](repeating:nil,count:2)
    var engaged:Bool {states[0] != nil || states[1] != nil}
    var active:[Bool] {states.map{$0 != nil}}

    init(_ body:Avatar){
        self.body=body
        joints=BodyMap.prefixes.enumerated().map{i,prefix in
            let rates:[(String,Float)]=[("clavicle",5),("scapula",5),("shoulder",3.8),
                                      ("elbow",5.2),("radius",6),("wrist",6)]
            let arm=rates.map{Joint(node:body[prefix+$0.0],rate:$0.1)}
            let hand=body.hands[i].jointNames.compactMap{name in
                body.hands[i].joints[name].map{Joint(node:$0,rate:8)}
            }
            return arm+hand
        }
    }

    /// Call on a stop/replacement event before the next motor step. The
    /// currently displayed rotations are captured, including a filtered pose
    /// when a second command interrupts an already ongoing transition.
    func begin(affected:[Bool],replacing:[Bool]=[false,false],priority:Bool=false){
        if priority {clear();return}
        for side in 0..<2 where (side<affected.count && affected[side]) || states[side] != nil {
            let visible=joints[side].map{$0.node.simdOrientation}
            states[side]=State(shown:visible,raw:states[side]?.raw)
            if (side<replacing.count && replacing[side]) || nearFace(side) {
                let pose=spatialPose(side)
                states[side]?.spatial=pose
                states[side]?.path=exitPath(side,pose.wrist)
                states[side]?.duration=1.1
            }
        }
    }

    static func armsControlled(by keys:Set<String>)->[Bool] {
        let arm:Set<String>=["shoulder","spread","elbow","twist","wrist","wristout","fist","thumb","index","middle","ring","little","splay","wave"]
        return ["r","l"].map{side in
            keys.contains(side=="r" ? "right":"left") || (side=="r" ? keys.contains("curl") : keys.contains("wave") || keys.contains("reach")) ||
                keys.contains{key in key.hasPrefix(side) && (Score.goalKeys.contains(key) || Score.offsetKeys.contains(key) ||
                    arm.contains(String(key.dropFirst())) || JointTracks.fingers.keys.contains(key))}
        }
    }

    private func spatialPose(_ side:Int)->Spatial {
        let p=BodyMap.prefixes[side],wrist=body[p+"wrist"],elbow=body[p+"elbow"],shoulder=body[p+"shoulder"]
        let root=body.torso
        let pole=elbow.simdConvertPosition(.zero,to:root)-shoulder.simdConvertPosition(.zero,to:root)
        return Spatial(wrist:wrist.simdConvertPosition(.zero,to:root),rotation:root.simdWorldOrientation.inverse*wrist.simdWorldOrientation,
                       pole:simd_normalize(pole))
    }

    private func nearFace(_ side:Int)->Bool {
        let p=BodyMap.prefixes[side],head=body["head"]
        let wrist:V=body[p+"wrist"].simdConvertPosition(.zero,to:head)
        let palm:V=body[p+"wrist"].simdConvertPosition(V(0,-0.048,0.0145),to:head)
        let tip:V=body.hands[side].joints[p+"index.dip"]!.simdConvertPosition(V(0,-0.0205,0),to:head)
        for point in [wrist,palm,tip] {
            if point.y <= -0.09 || point.y >= 0.17 {continue}
            if point.z <= 0.045 || point.z >= 0.23 {continue}
            if abs(point.x)<0.18 {return true}
        }
        return false
    }

    private func exitPath(_ side:Int,_ wrist:V)->[V] {
        let outward:Float=side==0 ? -1:1
        let local=body["head"].simdConvertPosition(wrist,from:body.torso)
        if nearFace(side) {
            // The fingertip or palm may still lie on the anterior head
            // surface. Withdraw it along the outward normal before lowering.
            let normal=body["head"].simdConvertVector(V(0,0,0.085),to:body.torso)
            let away=wrist+normal
            let front=V(away.x,away.y,max(0.25,away.z))
            return [front,V(outward*0.26,front.y,front.z)]
        }
        // Contacts high on the body clear the head laterally before
        // lowering the wrist. More central contacts withdraw anteriorly.
        if local.y > -0.10 && abs(local.x)<0.24 && abs(local.z)<0.25 {
            let lane=V(outward*max(0.28,abs(wrist.x)),wrist.y,max(0.17,wrist.z))
            let forward=V(outward*0.27,min(wrist.y,0.10),0.25)
            return [lane,forward]
        }
        if wrist.y > -0.35 && wrist.y < 0.22 && wrist.z<0.23 {
            return [V(wrist.x,wrist.y,max(0.25,wrist.z+0.08))]
        }
        return []
    }

    private func reachable(_ side:Int,_ point:V)->V {
        let p=BodyMap.prefixes[side],origin=body[p+"shoulder"].simdConvertPosition(.zero,to:body.torso)
        let upper=simd_length(body.rest(p+"elbow")-body.rest(p+"shoulder"))
        let lower=simd_length(body.rest(p+"wrist")-body.rest(p+"elbow"))
        let delta=point-origin,distance=simd_length(delta)
        return origin+delta*min(1,(upper+lower-0.006)/max(0.001,distance))
    }

    private func rotate(_ from:simd_quatf,_ to:simd_quatf,_ rate:Float,_ dt:Float,_ remaining:Float)->simd_quatf {
        let angle=2*acos(limit(abs(simd_dot(from.vector,to.vector)),0,1))
        let alpha=min(1,max(rate*dt/max(angle,0.00001),dt/remaining))
        return simd_slerp(from,to,alpha)
    }

    private func advance(_ side:Int,_ state:inout State,_ desired:Spatial,_ dt:Float,_ remaining:Float)->Bool {
        guard var pose=state.spatial else{return false}
        var destination=desired.wrist
        if state.waypoint<state.path.count {
            let next=reachable(side,state.path[state.waypoint])
            if simd_length(next-pose.wrist)<0.018 || state.elapsed > (state.waypoint==0 ? 0.35:0.58) {
                state.waypoint+=1
            }
            if state.waypoint<state.path.count {destination=reachable(side,state.path[state.waypoint])}
        }
        let clearing=state.waypoint<state.path.count
        let delta=destination-pose.wrist,distance=simd_length(delta)
        let alpha=min(1,max(1.65*dt/max(0.00001,distance),clearing ? 0:dt/remaining))
        let target=pose.wrist+delta*alpha
        if !clearing {
            pose.rotation=rotate(pose.rotation,desired.rotation,6,dt,remaining)
            let angle=acos(limit(simd_dot(pose.pole,desired.pole),-1,1))
            let factor=min(1,max(5.2*dt/max(0.00001,angle),dt/remaining))
            let mixed=pose.pole+(desired.pole-pose.pole)*factor
            if simd_length_squared(mixed)>0.000001 {pose.pole=simd_normalize(mixed)}
        }
        _=body.solveHand(side,target,pose.rotation,.zero,pose.pole,1)
        let actual=spatialPose(side)
        state.spatial=actual
        let angle=2*acos(limit(abs(simd_dot(actual.rotation.vector,desired.rotation.vector)),0,1))
        return !clearing && simd_length(actual.wrist-desired.wrist)<0.008 && angle<0.05 && simd_dot(actual.pole,desired.pole)>0.998
    }

    /// Restore the last intended joint orientations ahead of the ordinary
    /// motor step. HumanHand caches its own intended finger pose, so it must
    /// see that unfiltered pose on the next frame rather than a temporary one.
    func prepare(){
        for side in 0..<2 {
            guard let raw=states[side]?.raw else{continue}
            for (joint,rotation) in zip(joints[side],raw){joint.node.simdOrientation=rotation}
        }
    }

    /// Call after GoalSolver and before other presentation controllers.
    func apply(dt:Float){
        let step=limit(dt,0,0.08)
        for side in 0..<2 {
            guard var state=states[side] else{continue}
            state.elapsed+=step
            let current=joints[side].map{$0.node.simdOrientation}
            let desired=spatialPose(side)
            state.raw=current
            let remaining=max(0.001,state.duration-state.elapsed+step)
            var settled=true
            for i in joints[side].indices {
                if state.spatial != nil && i>=2 && i<6 {continue}
                let prior=state.shown[i],target=current[i]
                let angle=2*acos(limit(abs(simd_dot(prior.vector,target.vector)),0,1))
                let alpha=min(1,max(joints[side][i].rate*step/max(angle,0.00001),step/remaining))
                let rotation=simd_slerp(prior,target,alpha)
                joints[side][i].node.simdOrientation=rotation
                state.shown[i]=rotation
                if alpha<0.99999 && angle>0.0001 {settled=false}
            }
            if state.spatial != nil {
                settled=advance(side,&state,desired,step,remaining) && settled
                state.shown=joints[side].map{$0.node.simdOrientation}
                if state.elapsed>=state.duration {
                    // Finish at the exact intended pose. The catch-up rate
                    // above must make this final discrepancy small.
                    for (joint,rotation) in zip(joints[side],current){joint.node.simdOrientation=rotation}
                    settled=true
                }
            }
            states[side]=settled ? nil:state
        }
    }

    /// Priority controllers may take over immediately. No cached hand pose
    /// survives that event or becomes active after the priority motion ends.
    func clear(){
        prepare()
        states=[nil,nil]
    }
}
