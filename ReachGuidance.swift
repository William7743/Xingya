import Cocoa
import SceneKit

/// Finite trajectories controlled by a learned arm model. The presentation
/// loop is shared, while training is entirely separate from the live skeleton.
protocol FingerMotion:AnyObject {
    var hand:LiveReachHand {get}
    var involvesBothHands:Bool {get}
    var title:String {get}
    var finished:Bool {get}
    var aim:V? {get}
    func prepare(_ input:Frame)->Frame
    func apply(_ pose:Frame)
    func measured()
    func cancel()
}

extension FingerMotion {var involvesBothHands:Bool {false}}

/// The live character accepts spatial coordinates, never a screenshot. Pointer
/// targets are projected onto the avatar's moving, chest-relative reach plane.
final class ReachGuidance {
    enum Source {case cursor,fingertip,drawing,learned}
    private(set) var learned:FingerMotion?
    func followLearned(_ path:FingerMotion) {
        if engaged {stop(immediate:true)}
        hand=path.hand;source = .learned;learned=path
    }
    private(set) var art:StarMotion?
    private(set) lazy var ink=AirInk(body)
    func draw(_ pen:AirPen,hand:LiveReachHand,title:String){
        if engaged {stop(immediate:true)}
        self.hand=hand;source = .drawing
        art=StarMotion(pen,side:hand,title:title,arm:arm,ink:ink)
    }
    func observe(){
        if let path=learned {
            path.measured()
            if path.finished,learned === path {learned=nil;source=nil}
            return
        }
        guard let art else{return}
        art.observe()
        if art.finished {self.art=nil;source=nil}
    }
    private unowned let body:Avatar
    let arm:LiveReachController
    private(set) var source:Source?
    private(set) var hand=LiveReachHand.right
    var engaged:Bool {source != nil || arm.engaged}
    private var since:G=0,seen:G = -100
    private var stamp:TimeInterval = -1
    private let predictor=ReachPredictorV2(mode:.constantVelocity)
    private var lastTip:SIMD2<Float>?
    var trackingChanged:((Bool)->Void)?
    init(_ body:Avatar){self.body=body;arm=LiveReachController(body)}
    var description:String {
        if source == .fingertip && !arm.engaged {return "等待一只清晰的手"}
        let name=hand == .left ? "左手":"右手"
        if let learned {return (learned.involvesBothHands ? "双手":name)+learned.title}
        if let art {return name+"用星光画"+art.title}
        if source == nil {return name+"正在放下"}
        return name+(source == .cursor ? "跟随鼠标":"跟随镜头中的食指")
    }
    func start(_ target:Source,hand:LiveReachHand,at t:G) {
        if engaged {stop(immediate:true)}
        self.hand=hand;since=t;seen = -100;stamp = -1
        predictor.reset();lastTip=nil
        source=target
        if target == .cursor {arm.start(hand:hand)}
        else {trackingChanged?(true)}
    }
    func stop(immediate:Bool=false){
        if let path=learned {learned=nil;path.cancel()}
        if let art {art.cancel();self.art=nil}
        if source == .fingertip {trackingChanged?(false)}
        predictor.reset();lastTip=nil
        source=nil;seen = -100;stamp = -1
        if immediate {arm.reset()}else{arm.stop()}
    }
    func visual(_ sample:VisionSample,at t:G){
        guard source == .fingertip,sample.handUpdated,
              sample.timestamp>=Double(since),sample.timestamp>stamp,Double(t)>=sample.timestamp,
              Double(t)-sample.timestamp<=0.55 else{return}
        stamp=sample.timestamp
        guard sample.handAvailable,sample.handCount==1,let tip=sample.indexTip,
              tip.x.isFinite,tip.y.isFinite,(0...1).contains(tip.x),(0...1).contains(tip.y) else{
            if let tip=lastTip,arm.engaged {arm.update(tip)}
            predictor.reset();lastTip=nil;return
        }
        // The camera delivers unmirrored Vision coordinates, lower left at 0,0.
        let v=SIMD2<Float>(Float(1-2*tip.x),Float(2*tip.y-1))
        lastTip=v;seen=t
        _=predictor.observe(v,sampleTime:stamp,receivedAt:Double(t))
        if arm.engaged {arm.update(v)}else{arm.start(hand:hand,target:v)}
    }
    func pointer(_ mouse:P,frame:R)->SIMD2<Float> {
        let camera=body.camera,torso=body.torso
        let scale=Float(camera.camera?.orthographicScale ?? 1.019)*2/Float(max(1,frame.height))
        let chest=V(0,0.055,0.37)
        let position=torso.simdConvertPosition(chest,to:camera)
        let xAxis=torso.simdConvertVector(V(1,0,0),to:camera)
        let yAxis=torso.simdConvertVector(V(0,1,0),to:camera)
        let dx=Float(mouse.x-frame.midX)*scale-position.x
        let dy=Float(mouse.y-frame.midY)*scale-position.y
        let det=xAxis.x*yAxis.y-yAxis.x*xAxis.y
        guard det.isFinite,abs(det)>0.12,dx.isFinite,dy.isFinite else{return .zero}
        let x=(dx*yAxis.y-dy*yAxis.x)/det
        let y=(dy*xAxis.x-dx*xAxis.y)/det
        let ax=x/(x*hand.outward>=0 ? 0.42:0.18),ay=y/0.24
        return SIMD2<Float>(ax,ay)/max(1,abs(ax),abs(ay))
    }
    func prepare(_ frame:Frame,mouse:P,bounds:R,at t:G)->Frame{
        if let path=learned {return path.prepare(frame)}
        if source == .drawing {art?.advance(frame.dt)}
        if source == .cursor {arm.update(pointer(mouse,frame:bounds))}
        if source == .fingertip {
            // Never reach for stale coordinates, and never keep the extra
            // hand sampling rate alive if the user has left the frame.
            if (arm.engaged && t-seen>1.25) || (!arm.engaged && t-since>9){stop()}
            else if arm.engaged,let v=predictor.predict(at:Double(t)) {arm.update(v.point)}
        }
        return arm.prepare(frame)
    }
}
