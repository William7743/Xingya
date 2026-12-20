import SceneKit
import simd

/// Hand goals are resolved against this frame's thoracic coordinate system.
/// Body contacts track skinned mesh points; the arm solver retains bone lengths.
final class GoalSolver {
    private unowned let body:Avatar
    private let palm=V(0,-0.048,0.0145)
    private struct Landmark {
        let vertex:FootContactVertex
        let bone:String
        let normal:V
    }
    private struct Goal {
        let position:V
        let outward:V
        let offset:V
        let contact:Bool
        let strength:Float
    }
    private struct Plan {
        let rotation:simd_quatf
        let pole:V
        let reachable:V
        let score:Float
    }
    private var landmarks=[String:Landmark]()
    private(set) var targets=[V.zero,V.zero]
    private(set) var reached=[V.zero,V.zero]
    private(set) var strengths:[Float]=[0,0]
    private var previous=[simd_quatf?](repeating:nil,count:2)
    private var previousPole=[V?](repeating:nil,count:2)
    private(set) var crownSequence=[false,false]
    private var crownSolved=[false,false]
    private var frameDT:Float=1/60

    init(_ body:Avatar){self.body=body;loadLandmarks()}

    func apply(_ f:Frame,plannedGoalKeys:Set<String>?=nil){
        frameDT=limit(f.dt,0,1/20)
        crownSolved=[false,false]
        let declared=plannedGoalKeys ?? Set(f.values.keys)
        for i in 0..<2 {
            let prefix=i==0 ? "rto":"lto"
            let plannedOther=Score.handTargets.contains{
                $0 != "head" && $0 != "space" && declared.contains(prefix+$0)
            }
            let activeOther=Score.handTargets.contains{
                $0 != "head" && $0 != "space" && f[prefix+$0]>0.025
            }
            let wasCrown=crownSequence[i]
            let plannedHere=Score.handTargets.contains{declared.contains(prefix+$0)}
            let residual=max(f[prefix+"head"],f[prefix+"space"])>0.00001
            let explicitTail=plannedGoalKeys != nil && !plannedHere && wasCrown && residual
            crownSequence[i]=(declared.contains(prefix+"head") || explicitTail) && !plannedOther && !activeOther
            if wasCrown && !crownSequence[i] && !residual && !activeOther {
                previous[i]=nil;previousPole[i]=nil
            }
        }
        if !f.values.keys.contains(where:{Score.goalKeys.contains($0)}) {
            strengths=[0,0];previous=[nil,nil];previousPole=[nil,nil];return
        }
        let weights=(0..<2).map { i in
            Score.handTargets.map { max(0,f[(i==0 ? "rto":"lto")+$0]) }
        }
        strengths=weights.map { min(1,$0.reduce(0,+)) }
        for i in 0..<2 where crownSequence[i] && strengths[i]<=0.00001 {
            previous[i]=nil;previousPole[i]=nil
        }
        guard (strengths.max() ?? 0) > 0.00001 else {previous=[nil,nil];previousPole=[nil,nil];return}
        let offsets=(0..<2).map { i -> V in
            let key=i==0 ? "roff":"loff"
            return 0.45*V(f[key+"x"],f[key+"y"],f[key+"z"])
        }
        let hands=[body["R.wrist"],body["L.wrist"]]
        let otherName=["lhand","rhand"]
        let mutual=(0..<2).map{ i in weights[i][Score.handTargets.firstIndex(of:otherName[i])!] }
        for i in 0..<2 where strengths[i]>0.00001 {
            shapeHand(i,f,point:pointing(i,weights[i]),strength:strengths[i])
        }

        // Reciprocal hand targets meet at a common point before either side
        // moves. This avoids one hand chasing the other's previous solution.
        if mutual[0]>0.001 && mutual[1]>0.001 {
            let shared=V(0,0.115,0.30)+(offsets[0]+offsets[1])*0.5
            for i in 0..<2 {
                let inward:Float=i==0 ? 1:-1
                let contact=shared+V(-inward*0.0015,0,0)
                let rotation=orientation(direction:V(0,1,0),normal:V(inward,0,0))
                let plan=plan(i,contact,palm,rotation:rotation,normal:V(inward,0,0),contact:true)
                body.solveHand(i,contact,plan.rotation,palm,plan.pole,mutual[i])
                reached[i]=hands[i].simdConvertPosition(palm,to:body.torso)
                targets[i]=contact;previous[i]=plan.rotation;previousPole[i]=plan.pole
            }
            return
        }

        // An unassigned receiving hand may cooperate with a moving hand. Both
        // arms share the requested contact inside their reachable workspace.
        for i in 0..<2 where mutual[i]>0.001 && strengths[1-i]<0.001 {
            let receiver=1-i,receiverWrist=hands[receiver]
            let q=mutual[i]
            shapeHand(receiver,f,point:false,strength:q)
            let current=receiverWrist.simdConvertPosition(palm,to:body.torso)
            let shoulder=position(BodyMap.prefixes[i]+"shoulder"),receiverShoulder=position(BodyMap.prefixes[receiver]+"shoulder")
            let inward=normalized(V(shoulder.x-receiverShoulder.x,0,max(0,shoulder.z-receiverShoulder.z)),fallback:V(i==0 ? -1:1,0,0))
            let initialRotation=body.torso.simdWorldOrientation.inverse*receiverWrist.simdWorldOrientation
            let fingers=initialRotation.act(V(0,-1,0))
            let receiverRotation=orientation(direction:fingers,normal:inward)
            var meeting=current
            // Reserve a little bend in both elbows. Position the raised hand
            // toward the other arm only where the two reach limits require it.
            for _ in 0..<5 {
                let receiverPlan=plan(receiver,meeting,palm,rotation:receiverRotation,normal:inward,contact:true)
                let movingPlan=plan(i,meeting+offsets[i],palm,rotation:nil,normal:-inward,contact:true)
                let correction=(receiverPlan.reachable-meeting)+(movingPlan.reachable-(meeting+offsets[i]))
                if simd_length(correction)<0.002 {break}
                meeting+=correction*0.75
            }
            let receiverPlan=plan(receiver,meeting,palm,rotation:receiverRotation,normal:inward,contact:true)
            body.solveHand(receiver,meeting,receiverPlan.rotation,palm,receiverPlan.pole,q)
            previous[receiver]=receiverPlan.rotation;previousPole[receiver]=receiverPlan.pole
        }

        for i in 0..<2 where strengths[i]>0.00001 {
            guard let goal=resolve(i,weights[i],offsets[i]) else{continue}
            solve(i,goal)
        }
        // Several surfaces (e.g. the shoulder pad and elbow sleeve) are
        // skinned to the limb that has just moved. Re-sample BOTH arms' goals
        // at their new poses, and refine full-weight contacts if necessary.
        // Partial envelopes are solved only once to preserve their weight.
        for _ in 0..<2 {
            for i in 0..<2 where strengths[i]>0.98 {
                if let goal=resolve(i,weights[i],offsets[i]),goal.contact,
                   simd_length(hands[i].simdConvertPosition(goal.offset,to:body.torso)-goal.position)>0.0025 {
                    solve(i,goal)
                }
            }
        }
        for i in 0..<2 where strengths[i]>0.00001 {
            if let goal=resolve(i,weights[i],offsets[i]) {
                reached[i]=hands[i].simdConvertPosition(goal.offset,to:body.torso)
                targets[i]=goal.position
            }
        }
    }

    private func solve(_ side:Int,_ goal:Goal) {
        let plan=plan(side,goal.position,goal.offset,rotation:nil,normal:goal.contact ? -goal.outward:.zero,contact:goal.contact)
        var rotation=plan.rotation,pole=plan.pole
        if crownSequence[side] {
            let prefix=BodyMap.prefixes[side]
            let wrist=body[prefix+"wrist"]
            let current=body.torso.simdWorldOrientation.inverse*wrist.simdWorldOrientation
            let old=previous[side] ?? current
            let actualPole=position(prefix+"elbow")-position(prefix+"shoulder")
            let oldPole=normalized(previousPole[side] ?? actualPole,fallback:plan.pole)
            // Crown contact alternates between a free-space frame and a
            // downward-facing palm frame. Bound the planned wrist and elbow
            // directions across that change, once per rendered motor step.
            let step:Float=crownSolved[side] ? 0:frameDT
            let angular=2*acos(limit(abs(simd_dot(old.vector,rotation.vector)),0,1))
            rotation=simd_slerp(old,rotation,min(1,step*6/max(angular,0.00001)))
            let targetPole=normalized(pole,fallback:oldPole)
            let angle=acos(limit(simd_dot(oldPole,targetPole),-1,1))
            let blend=min(1,step*5/max(angle,0.00001))
            pole=normalized(oldPole+(targetPole-oldPole)*blend,fallback:oldPole)
            crownSolved[side]=true
        }
        reached[side]=body.solveHand(side,goal.position,rotation,goal.offset,pole,goal.strength)
        targets[side]=goal.position
        previous[side]=rotation;previousPole[side]=pole
    }

    private func pointing(_ i:Int,_ weights:[Float])->Bool{
        let pointNames=["nose","chin","forehead",i==0 ? "rshoulder":"lshoulder"]
        let pointWeight=pointNames.map{weights[Score.handTargets.firstIndex(of:$0)!]}.max() ?? 0
        return pointWeight>0.01 && pointWeight >= (weights.max() ?? 0)
    }

    private func shapeHand(_ i:Int,_ f:Frame,point:Bool,strength:Float){
        let key=i==0 ? "r":"l",names=["thumb","index","middle","ring","little"]
        guard abs(f[key+"fist"])<0.01,names.allSatisfy({abs(f[key+$0])<0.01}),
              !JointTracks.fingers.keys.contains(where:{$0.hasPrefix(key) && abs(f[$0])>0.01}) else{return}
        let desired:[Float]=point ? [0.25,-0.95,0.50,0.56,0.58]:[-0.12,-0.35,-0.35,-0.35,-0.35]
        body.hands[i].pose(fist:0,digits:desired.map{$0*strength},splay:0)
    }

    private func contactOffset(_ i:Int,_ point:Bool)->V{
        if point,let tip=body.hands[i].joints[BodyMap.prefixes[i]+"index.dip"]{
            return tip.simdConvertPosition(V(0,-0.0205,0),to:body[BodyMap.prefixes[i]+"wrist"])
        }
        return palm
    }

    private func resolve(_ i:Int,_ weights:[Float],_ shift:V)->Goal?{
        let p=BodyMap.prefixes[i],s:Float=i==0 ? -1:1
        var centroid=V.zero,normal=V.zero,total:Float=0,contactWeight:Float=0,pointWeight:Float=0
        let useOffset=contactOffset(i,pointing(i,weights))
        for (j,name) in Score.handTargets.enumerated() where weights[j]>0.00001 {
            let weight=weights[j]
            var v=V.zero,n=V.zero,contact=true
            let landmarkName=name==(i==0 ? "rshoulder":"lshoulder") ? (i==0 ? "rInnerShoulder":"lInnerShoulder"):name
            if let l=landmarks[landmarkName] {
                let t=body.torso.simdWorldTransform.inverse
                let transforms=body.joints.map{t*$0.simdWorldTransform}
                v=l.vertex.posed(transforms)
                n=body[l.bone].simdConvertVector(l.normal,to:body.torso)
            } else if name=="lhand" || name=="rhand" {
                let other=name=="lhand" ? 1:0,hand=body[BodyMap.prefixes[other]+"wrist"]
                let pad=hand.simdConvertPosition(palm,to:body.torso)
                let palmNormal=normalized(hand.simdConvertVector(V(0,0,1),to:body.torso),fallback:V(0,0,1))
                if other==i {v=pad;n = .zero;contact=false}
                else {
                    let from=position(p+"shoulder")-pad
                    let sign:Float=simd_dot(palmNormal,from)>=0 ? 1:-1
                    n=palmNormal*sign
                    v=sign>0 ? pad:hand.simdConvertPosition(V(0,-0.048,-0.016),to:body.torso)
                }
            } else if name=="center" {
                v=V(s*0.028,0.055,0.27);contact=false
            } else if name=="space" {
                v=position(p+"shoulder")+V(s*0.11,-0.10,0.23);contact=false
            } else {continue}
            centroid+=v*weight
            normal+=n*weight
            if contact {contactWeight+=weight}
            if ["forehead","chin","nose",i==0 ? "rshoulder":"lshoulder"].contains(name) {pointWeight+=weight}
            total+=weight
        }
        guard total>0 else{return nil}
        let n=normalized(normal,fallback:V(0,0,1))
        let contact=contactWeight>total*0.5
        // A few millimetres preserve the skin surfaces at the requested contact.
        let gap:Float=contact ? (pointWeight>total*0.5 ? 0.005:0.002):0
        let desired=centroid/total+shift+n*gap
        return Goal(position:contact ? desired:clearFreeSpace(desired),outward:n,offset:useOffset,contact:contact,strength:min(1,total))
    }

    private func plan(_ i:Int,_ goal:V,_ offset:V,rotation:simd_quatf?,normal:V,contact:Bool)->Plan{
        let p=BodyMap.prefixes[i],side:Float=i==0 ? -1:1
        let shoulder=position(p+"shoulder")
        let L=simd_length(body.rest(p+"elbow")-body.rest(p+"shoulder"))
        let M=simd_length(body.rest(p+"wrist")-body.rest(p+"elbow"))
        let toward=normalized(goal-shoulder,fallback:V(side,-1,0))
        let axis=normalized(normal,fallback:V(0,0,1))
        let initial=rotation ?? orientation(direction:toward,normal:contact ? axis:normalized(V(0,0,1)-toward*simd_dot(toward,V(0,0,1)),fallback:V(0,1,0)))
        var rotations: [simd_quatf]
        if contact && rotation==nil {
            rotations=[0,0.48,-0.48,0.95,-0.95,1.52,-1.52,3.14].map{simd_quatf(angle:$0,axis:axis)*initial}
            // Fingertip contact permits a different approach angle than a
            // flat palm. Use that freedom to avoid excessive wrist extension.
            if simd_length(offset)>0.10 {
                let tangent=rotations
                for pitch:Float in [-0.70,0.70] {
                    rotations+=tangent.map{$0*simd_quatf(angle:pitch,axis:V(1,0,0))}
                }
                // The same-side shoulder lies close to the shoulder joint.
                // A fingertip can approach it obliquely without forcing the
                // palm flat or extending the wrist beyond its useful range.
                if simd_length(goal-shoulder)<0.15 {
                    for d in [V(0,1,-0.8),V(0,1,0.8),V(-side,1,-0.5),
                              V(side,1,-0.5),V(-side,0,-1),V(side,0,-1),V(0,-1,-1)] {
                        let finger=normalized(d,fallback:toward)
                        let n=normalized(axis-finger*simd_dot(axis,finger),fallback:V(0,0,1))
                        rotations.append(orientation(direction:finger,normal:n))
                    }
                }
            }
        } else {rotations=[initial]}
        let poles:[V]=[V(side*0.22,-1,0.40),V(side*0.75,-0.80,0.30),V(side*0.48,-0.60,0.95),V(side*0.85,0.05,0.85),V(side*0.85,0.8,0.32)]
        var best:Plan?
        let toHead=body["head"].simdWorldTransform.inverse*body.torso.simdWorldTransform
        for rotation in rotations {
            let aim=goal-rotation.act(offset)
            let ray=aim-shoulder
            let distance=limit(simd_length(ray),sqrt(L*L+M*M+2*L*M*cos(2.50)),L+M-0.002)
            let direction=normalized(ray,fallback:toward)
            let wrist=shoulder+direction*distance
            let along=(L*L+distance*distance-M*M)/(2*distance)
            for pole in poles {
                let radial=normalized(pole-direction*simd_dot(pole,direction),fallback:V(side,0,0))
                let elbow=shoulder+direction*along+radial*sqrt(max(0,L*L-along*along))
                let forearm=normalized(wrist-elbow,fallback:toward)
                let fingers=rotation.act(V(0,-1,0))
                let flex=acos(limit(simd_dot(forearm,fingers),-1,1))
                var score=simd_length(aim-wrist)*13+0.28*flex+max(0,flex-0.9)*1.4+max(0,flex-1.40)*18
                score+=collision(elbow,toHead)*2
                // Low goals use a low elbow so the forearm crosses the chest
                // below the face. Overhead reaches keep the elevation option.
                if goal.y<shoulder.y+0.13 { score+=9*max(0,elbow.y-shoulder.y+0.035) }
                for sample in [0.22,0.45,0.7,0.9] as [Float]{
                    score+=collision(elbow+(wrist-elbow)*sample,toHead)
                }
                if let old=previous[i] {
                    score+=0.18*(1-abs(simd_dot(old.vector,rotation.vector)))
                }
                if let oldPole=previousPole[i] {score+=0.07*(1-simd_dot(normalized(oldPole,fallback:pole),normalized(pole,fallback:oldPole)))}
                if score < (best?.score ?? .infinity) {
                    best=Plan(rotation:rotation,pole:pole,reachable:wrist+rotation.act(offset),score:score)
                }
            }
        }
        return best!
    }

    private func collision(_ position:V,_ toHead:simd_float4x4)->Float{
        var result:Float=0
        if position.y > -0.37 && position.y < 0.19 {
            let x=position.x/0.185,z=(position.z-0.006)/0.137
            result+=max(0,1-sqrt(x*x+z*z))
        }
        let local=toHead*SIMD4<Float>(position,1)
        let h=V(local.x/0.123,(local.y-0.064)/0.145,local.z/0.152)
        result+=1.2*max(0,1-simd_length(h))
        return result
    }

    private func clearFreeSpace(_ position:V)->V {
        var point=position
        if point.y > -0.37 && point.y < 0.18 {
            let x=point.x/0.205,z=(point.z-0.006)/0.162
            if x*x+z*z<1 {point.z=0.006+0.162*sqrt(max(0,1-x*x))}
        }
        let head=body["head"]
        var local=head.simdConvertPosition(point,from:body.torso)-V(0,0.064,0)
        let radii=V(0.125,0.145,0.150)
        let size=simd_length(local/radii)
        if size<1 {
            if size<0.001 {local=V(0,0,0.150)} else {local/=size}
            point=head.simdConvertPosition(local+V(0,0.064,0),to:body.torso)
        }
        return point
    }

    private func orientation(direction:V,normal:V)->simd_quatf{
        let z=normalized(normal,fallback:V(0,0,1))
        let tangent=direction-z*simd_dot(direction,z)
        let fallback=abs(z.y)<0.85 ? V(0,1,0):V(1,0,0)
        let y = -normalized(tangent,fallback:normalized(fallback-z*simd_dot(fallback,z),fallback:V(1,0,0)))
        let x=normalized(simd_cross(y,z),fallback:V(1,0,0))
        return simd_normalize(simd_quatf(simd_float3x3(columns:(x,y,z))))
    }

    private func position(_ name:String)->V{body[name].simdConvertPosition(.zero,to:body.torso)}
    private func normalized(_ a:V,fallback:V)->V{simd_length_squared(a)>0.0000001 ? simd_normalize(a):simd_normalize(fallback)}

    private func loadLandmarks(){
        guard let mesh=body.flesh.geometry,let vertices=mesh.sources(for:.vertex).first,let skin=body.contactSkin else{return}
        let candidates:[(String,String,V,V)]=[
            ("head","head",V(0,1.756,-0.015),V(0,1,0)),
            ("forehead","head",V(0,1.654,0.108),V(0,0.12,1)),
            ("nose","head",V(0,1.590,0.120),V(0,0,1)),
            ("chin","jaw",V(0,1.533,0.096),V(0,-0.30,1)),
            ("chest","T4",V(0,1.367,0.145),V(0,0,1)),
            ("belly","T12",V(0,1.174,0.104),V(0,0,1)),
            ("rshoulder","R.shoulder",V(-0.171,1.425,0.075),V(-0.18,0.16,1)),
            ("lshoulder","L.shoulder",V(0.171,1.425,0.075),V(0.18,0.16,1)),
            ("rInnerShoulder","R.scapula",V(-0.133,1.428,0.065),V(-0.20,0.24,1)),
            ("lInnerShoulder","L.scapula",V(0.133,1.428,0.065),V(0.20,0.24,1)),
            ("relbow","R.elbow",V(-0.221,1.201,0.071),V(0,0,1)),
            ("lelbow","L.elbow",V(0.221,1.201,0.071),V(0,0,1)),
            ("rhip","R.hip",V(-0.129,1.018,0.100),V(-0.25,0,1)),
            ("lhip","L.hip",V(0.129,1.018,0.100),V(0.25,0,1))
        ]
        var best=[Float](repeating:.infinity,count:candidates.count),selection=[Int](repeating:0,count:candidates.count)
        vertices.data.withUnsafeBytes { points in
            let indices=skin.boneIndices,weights=skin.boneWeights
            indices.data.withUnsafeBytes { ids in
                weights.data.withUnsafeBytes { ws in
                    func vertex(_ i:Int)->V{
                        let at=vertices.dataOffset+i*vertices.dataStride
                        return V(points.loadUnaligned(fromByteOffset:at,as:Float.self),points.loadUnaligned(fromByteOffset:at+4,as:Float.self),points.loadUnaligned(fromByteOffset:at+8,as:Float.self))
                    }
                    for i in 0..<vertices.vectorCount {
                        let p=vertex(i)
                        for (j,c) in candidates.enumerated(){
                            let d=simd_length_squared(p-c.2)
                            if d<best[j] {best[j]=d;selection[j]=i}
                        }
                    }
                    for (j,c) in candidates.enumerated(){
                        let i=selection[j],p=vertex(i)
                        let ids=ids.loadUnaligned(fromByteOffset:indices.dataOffset+i*indices.dataStride,as:SIMD4<UInt16>.self)
                        let w=ws.loadUnaligned(fromByteOffset:weights.dataOffset+i*weights.dataStride,as:SIMD4<Float>.self)
                        landmarks[c.0]=Landmark(vertex:FootContactVertex(p,ids,w,body.map.bones),bone:c.1,normal:normalized(c.3,fallback:V(0,0,1)))
                    }
                }
            }
        }
    }
}
