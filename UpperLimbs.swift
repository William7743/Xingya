import SceneKit
import simd

extension Avatar {
    /// Call after the pelvis and spine are posed, before rendering the frame.
    /// Targets, collision volumes and IK are all in the character pose's space.
    func moveArms(_ f: Frame) {
        let gait=uaClamp(abs(f.speed),0,1.35)
        let breathe=f.breathing
        let work=uaClamp(f.work,0,1),alert=uaClamp(f.alert,0,1)
        let sleep=uaClamp(f.sleep,0,1),squat=max(0,f["squat"])
        let bow=max(0,f["bend"])
        let identity=simd_quatf(angle:0,axis:SIMD3<Float>(1,0,0))
        for (i,p) in BodyMap.prefixes.enumerated() {
            let side:Float=i==0 ? -1:1
            let key=i==0 ? "r":"l"
            let clavicle=self[p+"clavicle"],scapula=self[p+"scapula"]
            let shoulder=self[p+"shoulder"],elbow=self[p+"elbow"]
            let radius=self[p+"radius"],wrist=self[p+"wrist"]
            let fingerKeys=["thumb","index","middle","ring","little"]
            let digit=fingerKeys.map { uaClamp(f[key+$0],-1,1) }
            let manualFist=uaClamp(f[key+"fist"],-1,1)
            let splay=uaClamp(f[key+"splay"],-1,1)
            let wave=uaClamp(f[key+"wave"]+(i==1 ? f["wave"]:0),-1,1)
            let waveStrength=uaClamp(abs(wave)*1.65,0,1)
            let lift=uaClamp(max(f[i==0 ? "right":"left"],waveStrength*0.80),0,1)
            let spread=uaClamp(f[key+"spread"],-1,1)
            let reach:Float=i==1 ? uaClamp(f["reach"],-1,1):0
            let curl=uaClamp(f[key+"elbow"]+(i==0 ? f["curl"]:0),-1,1)
            let shrug=uaClamp(f[key+"shoulder"],-1,1)
            let twist=uaClamp(f[key+"twist"],-1,1)
            let wristFlex=uaClamp(f[key+"wrist"],-1,1)
            let wristOut=uaClamp(f[key+"wristout"],-1,1)
            let victory=uaSmooth(min(-digit[1],-digit[2],digit[3],digit[4]))
            let thumbs=uaSmooth(min(-digit[0],digit[1],digit[2],digit[3],digit[4]))
            let fingerActivity=max(abs(manualFist),abs(splay)*0.7,digit.map{abs($0)}.max() ?? 0)
            let presentation=max(fingerActivity*0.83,victory,thumbs,
                                 abs(twist)*0.62,abs(wristFlex)*0.50,abs(wristOut)*0.42)
            let explicit=max(lift,abs(spread),abs(reach),abs(curl)*0.85,presentation)
            let working=work*(1-uaClamp(explicit*1.3,0,1))*(1-min(1,gait))*(1-sleep)
            let phase=f.stride+(i==0 ? 0:Float.pi)

            // Shoulder girdle glides with respiration, shrug and scapular upward rotation.
            let elevation=max(lift,max(0,spread)*0.55,presentation*0.4)
            clavicle.simdOrientation=uaQ(side*(0.13*shrug+0.09*elevation+0.005*breathe),SIMD3(0,0,1))
                * uaQ(-side*(0.045*working+0.025*alert),SIMD3(0,1,0))
            scapula.simdOrientation=uaQ(side*(0.15*elevation+0.055*shrug),SIMD3(0,0,1))
                * uaQ(-side*(0.055*working+0.025*max(0,reach)),SIMD3(0,1,0))
            shoulder.simdOrientation=identity;elbow.simdOrientation=identity
            radius.simdOrientation=identity;wrist.simdOrientation=identity
            let origin=shoulder.simdConvertPosition(.zero,to:pose)
            let upperRest=rest(p+"elbow")-rest(p+"shoulder")
            let lowerRest=rest(p+"wrist")-rest(p+"elbow")
            let upperLength=simd_length(upperRest),lowerLength=simd_length(lowerRest)

            // At phase zero the same-side leg is forward and this hand swings back.
            let swing = -cos(phase)*gait*(0.135+0.025*min(1,gait))
            var target=origin+SIMD3(side*(0.146+0.008*breathe+0.014*gait),
                -0.431+0.052*gait+0.008*gait*sin(phase),0.025+swing+f.sweepBias[i])
            target=uaMix(target,origin+SIMD3(side*0.128,-0.425,0.067),sleep*0.7)
            target=uaMix(target,origin+SIMD3(side*0.165,-0.340,0.155),squat*0.50)
            target=uaMix(target,origin+SIMD3(side*0.145,-0.405,0.105),bow*0.50)
            target=uaMix(target,origin+SIMD3(side*0.193,-0.220,0.192),alert*0.74)

            // Weight settles on one hip while attending to the user.
            let thinking=origin+SIMD3<Float>(side*(i==0 ? 0.099:0.138),i==0 ? -0.32:-0.402,i==0 ? 0.166:0.088)
            target=uaMix(target,thinking,working)

            target=uaMix(target,origin+SIMD3(side*0.198,0.217,0.125),lift)
            if spread>=0 {
                target=uaMix(target,origin+SIMD3(side*0.435,-0.006,0.048),spread)
            } else {
                target=uaMix(target,origin+SIMD3(side*0.073,-0.354,0.170),-spread)
            }
            if abs(reach)>0 {
                target=uaMix(target,origin+SIMD3(side*(reach>0 ? 0.326:0.085),-0.100,0.237),abs(reach))
            }
            if curl>=0 {
                target=uaMix(target,origin+SIMD3(side*0.126,-0.100+lift*0.20,0.201),curl*0.91)
            } else {
                let d=uaUnit(target-origin,fallback:SIMD3(side*0.25,-1,0))
                target=uaMix(target,origin+d*(upperLength+lowerLength-0.004),-curl)
            }
            let autoPresent=presentation*(1-max(lift,abs(spread),abs(reach)))
            let show=origin+SIMD3(side*(0.149+0.041*thumbs),0.007,0.225)
            target=uaMix(target,show,autoPresent*0.94)
            target.x += side*wave*0.020
            target.z += waveStrength*0.012

            // Keep the torso clear and leave fingertip/head room inside the 1.61 x 2.038 m view.
            target.x=uaClamp(target.x,-0.618,0.618)
            target.y=min(target.y,1.715)
            target=uaTorsoClear(target,torso:torso,space:pose,margin:0.035)
            let minDistance=sqrt(upperLength*upperLength+lowerLength*lowerLength
                + 2*upperLength*lowerLength*cos(2.48)) // <=142 degrees elbow flexion
            let delta=target-origin
            let distance=uaClamp(simd_length(delta),minDistance,upperLength+lowerLength-0.003)
            target=origin+uaUnit(delta,fallback:SIMD3(side*0.3,-1,0))*distance
            let pole=uaUnit(SIMD3<Float>(side*(0.82-0.16*thumbs),-0.48,-0.24+0.12*working),fallback:SIMD3(side,0,0))
            var bend=uaElbow(origin,target,pole,upperLength,lowerLength)
            // An outward pole avoids the chest even during cross-body or deep flexion blends.
            let localBend=torso.simdConvertPosition(bend,from:pose)
            let clearance=sqrt(pow(localBend.x/0.215,2)+pow(max(0,localBend.z)/0.155,2))
            let vertical=uaClamp((localBend.y+0.40)/0.08,0,1)*uaClamp((0.23-localBend.y)/0.07,0,1)
            let avoid=uaClamp((1.12-clearance)/0.32,0,1)*vertical
            if avoid>0.001 {
                let safePole=uaMix(pole,SIMD3(side,-0.13,0.12),avoid*avoid*(3-2*avoid))
                bend=uaElbow(origin,target,safePole,upperLength,lowerLength)
            }
            let upper=uaUnit(bend-origin,fallback:upperRest)
            let lower=uaUnit(target-bend,fallback:lowerRest)
            let hinge=uaUnit(simd_cross(upper,lower),fallback:simd_cross(upper,SIMD3(0,0,1)))
            let upperRotation=uaBoneFrame(upperRest,upper,hinge)
            let lowerRotation=uaBoneFrame(lowerRest,lower,hinge)
            uaSetPoseOrientation(shoulder,upperRotation,space:pose)
            uaSetPoseOrientation(elbow,lowerRotation,space:pose)

            // Radius is a true longitudinal rotation: its child wrist stays on the bone chain.
            let showing=max(autoPresent,lift*0.88,waveStrength,victory,thumbs)
            var fingerDirection=lower
            fingerDirection=uaUnit(uaMix(fingerDirection,SIMD3(side*0.09,1,0.04),showing*0.64),fallback:lower)
            let thumbDirection=SIMD3<Float>(side*0.705,0.709,0.025)
            fingerDirection=uaUnit(uaMix(fingerDirection,thumbDirection,thumbs*0.85),fallback:lower)
            let originalPalm=lowerRotation.act(SIMD3<Float>(0,0,1))
            // Blend roll angles, not antipodal normal vectors (which can flip near a wave trough).
            let frontRoll=uaRoll(originalPalm,SIMD3(0,0,1),axis:lower)
            let frontWeight=showing*uaClamp((1-abs(lower.z))/0.35,0,1)
            var pronation=frontRoll*frontWeight+0.21*side*working
            if abs(twist)>0.001 {
                let up=SIMD3<Float>(0,twist>0 ? 1:-1,0)
                let requested=abs(simd_dot(lower,up))<0.92 ? uaRoll(originalPalm,up,axis:lower) : side*twist*1.4
                pronation=pronation*(1-abs(twist))+requested*abs(twist)
            }
            pronation=uaClamp(pronation,-1.52,1.52)
            let radiusAxis=uaUnit(rest(p+"wrist")-rest(p+"radius"),fallback:SIMD3(0,-1,0))
            radius.simdOrientation=uaFiltered(radius,uaQ(pronation,radiusAxis),time:f.t,rate:3.5)
            let parentOrientation=pose.simdWorldOrientation.inverse*radius.simdWorldOrientation
            let desiredLocal=parentOrientation.inverse.act(fingerDirection)
            let flex = -atan2(desiredLocal.z,-desiredLocal.y)
            let deviation=atan2(desiredLocal.x,sqrt(desiredLocal.y*desiredLocal.y+desiredLocal.z*desiredLocal.z))
            let finalFlex=uaClamp(flex-wristFlex*1.02,-1.05,0.95)
            let finalDeviation=uaClamp(deviation+side*(wristOut*0.40+wave*0.29),-0.47,0.47)
            let wristRotation=uaQ(finalDeviation,SIMD3(0,0,1))*uaQ(finalFlex,SIMD3(1,0,0))
            wrist.simdOrientation=uaFiltered(wrist,wristRotation,time:f.t,rate:5.0)

            let automaticFist=0.09*gait+0.08*sleep-0.72*waveStrength-0.40*alert
            let handFist=manualFist+automaticFist*(1-abs(manualFist))*(1-working)
            let workDigits:[Float]=[0.07,0.059,0.15,0.17,0.19]
            let handDigits=(0..<5).map { digit[$0]+working*workDigits[$0]*(1-abs(digit[$0])) }
            hands[i].pose(fist:handFist,digits:handDigits,splay:splay+0.35*victory+0.20*waveStrength+0.14*alert)
        }
    }
}

private func uaClamp(_ v:Float,_ lo:Float,_ hi:Float)->Float {min(hi,max(lo,v))}
final class UARotationFilter:NSObject {
    var rotation:simd_quatf,time:Float
    init(_ q:simd_quatf,_ t:Float){rotation=q;time=t}
}
extension Avatar {
private func uaFiltered(_ node:SCNNode,_ target:simd_quatf,time:Float,rate:Float)->simd_quatf {
    let key=ObjectIdentifier(node)
    guard let filter=armFilters[key] else {
        armFilters[key]=UARotationFilter(target,time);return target
    }
    let step=time-filter.time
    if step>0 && step<0.25 {
        let angle=2*acos(uaClamp(abs(simd_dot(filter.rotation.vector,target.vector)),0,1))
        let blend=min(1-exp(-step*22),rate*step/max(angle,0.00001))
        filter.rotation=simd_slerp(filter.rotation,target,blend)
    } else {filter.rotation=target}
    filter.time=time
    return filter.rotation
}
}
private func uaSmooth(_ x:Float)->Float {let t=uaClamp((x-0.20)/0.65,0,1);return t*t*(3-2*t)}
private func uaQ(_ a:Float,_ axis:SIMD3<Float>)->simd_quatf {simd_quatf(angle:a,axis:axis)}
private func uaMix(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ t:Float)->SIMD3<Float> {a+(b-a)*uaClamp(t,0,1)}
private func uaUnit(_ v:SIMD3<Float>,fallback:SIMD3<Float>)->SIMD3<Float> {
    if simd_length_squared(v)>0.0000001 {return simd_normalize(v)}
    return simd_length_squared(fallback)>0.0000001 ? simd_normalize(fallback):SIMD3(1,0,0)
}
private func uaElbow(_ origin:SIMD3<Float>,_ target:SIMD3<Float>,_ pole:SIMD3<Float>,_ upper:Float,_ lower:Float)->SIMD3<Float> {
    let d=target-origin,length=simd_length(d),axis=uaUnit(d,fallback:SIMD3(0,-1,0))
    let along=(length*length+upper*upper-lower*lower)/(2*max(length,0.0001))
    let radial=uaUnit(pole-axis*simd_dot(pole,axis),fallback:SIMD3(1,0,0))
    return origin+axis*along+radial*sqrt(max(0,upper*upper-along*along))
}
private func uaBoneFrame(_ rest:SIMD3<Float>,_ desired:SIMD3<Float>,_ hinge:SIMD3<Float>)->simd_quatf {
    let d0=uaUnit(rest,fallback:SIMD3(0,-1,0)),d1=uaUnit(desired,fallback:d0)
    let h0=uaUnit(simd_cross(d0,SIMD3(0,0,1)),fallback:SIMD3(-1,0,0))
    let h1=uaUnit(hinge-d1*simd_dot(hinge,d1),fallback:h0)
    let bind=simd_float3x3(columns:(h0,d0,simd_cross(h0,d0)))
    let posed=simd_float3x3(columns:(h1,d1,simd_cross(h1,d1)))
    return simd_normalize(simd_quatf(posed*bind.transpose))
}
private func uaSetPoseOrientation(_ node:SCNNode,_ q:simd_quatf,space:SCNNode) {
    guard let parent=node.parent else{return}
    node.simdOrientation=simd_normalize(parent.simdWorldOrientation.inverse*space.simdWorldOrientation*q)
}
private func uaRoll(_ from:SIMD3<Float>,_ to:SIMD3<Float>,axis:SIMD3<Float>)->Float {
    let a=uaUnit(from-axis*simd_dot(from,axis),fallback:SIMD3(0,0,1))
    let b=uaUnit(to-axis*simd_dot(to,axis),fallback:a)
    return atan2(simd_dot(axis,simd_cross(a,b)),uaClamp(simd_dot(a,b),-1,1))
}
private func uaTorsoClear(_ p:SIMD3<Float>,torso:SCNNode,space:SCNNode,margin:Float)->SIMD3<Float> {
    var local=torso.simdConvertPosition(p,from:space)
    guard local.y > -0.39 && local.y < 0.21 else{return p}
    let xRadius:Float=0.165+margin,zRadius:Float=0.105+margin
    let x=local.x/xRadius,z=(local.z-0.006)/zRadius
    if x*x+z*z < 1 {
        local.z=0.006+zRadius*sqrt(max(0,1-x*x))
        return torso.simdConvertPosition(local,to:space)
    }
    return p
}

// End-effector solver shared by grip, touch, workspace and moving-body goals.
// The target and wrist orientation are expressed in the current thoracic frame.
// Return the actual end effector after reach limits, never stretch the bones.
extension Avatar {
    @discardableResult func solveHand(_ side:Int,_ goal:V,_ rotation:simd_quatf,_ offset:V,
                                      _ pole:V,_ blend:Float)->V {
        let p=BodyMap.prefixes[side],q=uaClamp(blend,0,1)
        let space=torso,shoulder=self[p+"shoulder"],arm=self[p+"elbow"],wrist=self[p+"wrist"],radius=self[p+"radius"]
        let upper=rest(p+"elbow")-rest(p+"shoulder"),lower=rest(p+"wrist")-rest(p+"elbow")
        let L=simd_length(upper),M=simd_length(lower)
        let o=shoulder.simdConvertPosition(.zero,to:space)
        let p0=wrist.simdConvertPosition(.zero,to:space)
        let r0=space.simdWorldOrientation.inverse*wrist.simdWorldOrientation
        let e0=arm.simdConvertPosition(.zero,to:space)
        let aim=uaMix(p0,goal-rotation.act(offset),q)
        let ray=aim-o
        let distance=uaClamp(simd_length(ray),sqrt(L*L+M*M+2*L*M*cos(2.53)),L+M-0.0015)
        let target=o+uaUnit(ray,fallback:V(0,-1,0))*distance
        let e=uaElbow(o,target,uaMix(uaUnit(e0-o,fallback:pole),pole,q),L,M)
        let b=uaUnit(e-o,fallback:upper),c=uaUnit(target-e,fallback:lower)
        let h=uaUnit(simd_cross(b,c),fallback:V(1,0,0))
        uaSetPoseOrientation(shoulder,uaBoneFrame(upper,b,h),space:space)
        uaSetPoseOrientation(arm,uaBoneFrame(lower,c,h),space:space)
        let final=simd_slerp(r0,rotation,q)
        let normal=V(0,0,1)
        let total=space.simdWorldOrientation.inverse*arm.simdWorldOrientation
        let spin=uaRoll(total.act(normal),final.act(normal),axis:c)
        let twist=uaQ(uaClamp(spin,-1.60,1.60),uaUnit(lower,fallback:V(0,-1,0)))
        radius.simdOrientation=simd_slerp(radius.simdOrientation,twist,q)
        uaSetPoseOrientation(wrist,final,space:space)
        return wrist.simdConvertPosition(offset,to:space)
    }
}
