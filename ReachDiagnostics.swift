import Cocoa
import SceneKit

enum ReachDiagnostics {
    /// Simulated coordinates only. The running desktop pointer and the camera
    /// are never sampled by this suite. It drives the same body, IK and view.
    static func verify(_ host:Companion,at initial:G,_ check:(String,Bool)->Void)->Int{
        let p=host.pet!,hand=p.reach.arm
        var t=initial,n=0
        host.freeze()
        func tick(_ count:Int,observe:((Int)->Void)?=nil) {
            for i in 0..<count {
                autoreleasepool{t+=1/60;p.tick(at:t);n+=1;observe?(i)}
            }
        }
        func project(_ local:V)->P {
            let c=p.body.camera
            let v=p.body.torso.simdConvertPosition(local,to:c)
            let scale=p.panel.frame.height/(2*G(c.camera?.orthographicScale ?? 1.019))
            return P(x:p.panel.frame.midX+G(v.x)*scale,y:p.panel.frame.midY+G(v.y)*scale)
        }
        func miss(_ local:V,_ pointer:P)->Float {
            let v=project(local)
            return Float(hypot(v.x-pointer.x,v.y-pointer.y))
        }
        func command(_ phrase:String)->Bool {host.acceptWords(phrase,fromEar:false,fast:"")}
        tick(84)
        check("camera command never grants itself access",command("跟着我的指尖") && !host.sight.enabled && !p.reach.engaged)
        let sideMismatch=host.acceptWords("右手跟着鼠标",fromEar:true,fast:"左手跟着鼠标")
        check("opposite spoken hands abstain",sideMismatch && !p.reach.engaged)
        check("explanatory pointer question not an action",LiveReachRequest.parse("how do i follow my cursor")==nil)
        check("localized live pointer request",command("用右手跟着我的鼠标") && p.reach.source == .cursor && p.reach.hand == .right)
        var worst:Float=0,observed=0
        for (i,pt) in [V(-0.23,0.18,0.37),V(0.10,0.05,0.37),V(0.26,-0.07,0.37)].enumerated() {
            if i==2 {
                check("switch pointer hands",command("follow my cursor with your left hand") && p.reach.hand == .left)
            }
            let target=project(pt)
            p.diagnosticPointer=target
            tick(108){index in
                if index>86 && hand.following {
                    observed+=1;worst=max(worst,miss(hand.reached,target))
                }
            }
        }
        check("screen to torso to projected fingertip",observed==63 && worst<2.5 && p.goal==nil)
        print("live pointer worst points",worst,"observations",observed)
        check("stop live tracking",command("停止跟随") && p.reach.source==nil)
        tick(100)
        check("smooth pointer withdrawal finished",!p.reach.engaged && !p.handExit.engaged)
        p.diagnosticPointer=nil
        var switches=[Bool]()
        p.reach.trackingChanged={switches.append($0)}
        p.reach.start(.fingertip,hand:.right,at:t)
        func sample(_ stamp:G,_ u:Double,_ count:Int)->VisionSample{
            VisionSample(timestamp:Double(stamp),faceCount:0,face:nil,faceConfidence:0,yaw:nil,pitch:nil,roll:nil,
                         faceScale:nil,approaching:0,smile:nil,mouthOpen:nil,speechActivity:nil,handCount:count,
                         handGesture:nil,handConfidence:0,handAvailable:true,handUpdated:true,indexTip:P(x:u,y:0.64))
        }
        p.reach.visual(sample(t-2,0.2,1),at:t)
        p.reach.visual(sample(t,0.2,2),at:t)
        check("reject stale or multiple hands",!hand.engaged)
        let earlier=sample(t,0.3,1)
        p.reach.visual(sample(t,0.8,1),at:t)
        p.reach.visual(earlier,at:t)
        tick(75){i in if i%9==0 {p.reach.visual(sample(t,0.8,1),at:t)}}
        let distance=simd_distance(hand.reached,hand.intended)
        check("single mirrored index tip",hand.following && abs(hand.rawTarget.x+0.6)<0.001 && abs(hand.rawTarget.y-0.28)<0.001 && distance<0.006)
        print("camera-coordinate target error mm",distance*1000)
        tick(183)
        check("missing visual target releases arm and extra sampling",!p.reach.engaged && switches==[true,false])
        p.reach.trackingChanged=nil
        _=command("右手跟着鼠标");tick(90);_=command("微笑")
        check("new instruction releases tracking",!p.reach.engaged && p.live != nil)
        host.freeze();tick(96)
        check("no continued sensors or tool access",!host.sight.enabled && !host.ear.active && host.brain.process==nil)
        return n
    }
}
