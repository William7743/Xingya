import SceneKit
import simd

/// Owns a finite right-hand demonstration and releases it into the next
/// animation. A high-priority solver always runs after the release blend.
final class SignPerformance {
    private let motion:PlayHand
    private let chain:[SCNNode]
    private var remaining:Float=0
    private var releaseFrom=[simd_quatf]()
    private var restore=[simd_quatf]()
    private var elapsed:Float=0
    private let exitTime:Float=0.33
    var active:Bool {motion.isActive || !releaseFrom.isEmpty}
    var sign:PlayHand.Sign? {motion.isActive ? motion.sign:nil}
    var presented:Bool {motion.isPresented}
    init(_ avatar:Avatar) {
        motion=PlayHand(avatar)
        let names=["R.shoulder","R.elbow","R.radius","R.wrist"]
        let hand=avatar.hands[0]
        chain=names.map{avatar[$0]}+hand.jointNames.compactMap{hand.joints[$0]}
    }
    func show(_ value:PlayHand.Sign,hold:Float=2.7){
        remaining=min(6,max(1.1,hold))
        motion.show(value)
    }
    func stop(){remaining=0;motion.stop()}
    /// Capture current bone transforms once, never a screen image.
    func transfer(){
        guard motion.isActive else{return}
        if motion.weight>0 {
            releaseFrom=chain.map{$0.simdOrientation};elapsed=0
        }
        remaining=0;motion.reset()
    }
    func prepare(){
        // Hand.pose can legitimately reuse the last raw pose. Do not let the
        // presentation correction become its new starting point.
        if !restore.isEmpty {
            for (node,rotation) in zip(chain,restore){node.simdOrientation=rotation}
            restore.removeAll(keepingCapacity:true)
        }
    }
    func apply(_ frame:Frame,canSign:Bool) {
        guard active else{return}
        let dt=max(0,min(0.075,frame.dt))
        if !canSign {transfer()}
        if motion.isActive {
            remaining-=dt
            if remaining<=0 {motion.stop()}
            motion.update(frame)
        }
        guard !releaseFrom.isEmpty else{return}
        elapsed+=dt
        let x=min(1,elapsed/exitTime)
        if x>=1 {releaseFrom=[];return}
        let u=x*x*(3-2*x)
        for (node,start) in zip(chain,releaseFrom){
            let goal=node.simdOrientation
            restore.append(goal)
            node.simdOrientation=simd_slerp(start,goal,u)
        }
    }
}
