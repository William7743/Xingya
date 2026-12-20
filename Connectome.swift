import Cocoa
import simd
// All access to the mutable C++ network is serialized. Geometry is prepared only
// for the activity inspector. The drawing thread never waits for a simulation.
private final class FlyWorker {
    private var handle:UnsafeMutableRawPointer?
    private var active=[UInt32](repeating:0,count:139255)
    func load(_ path:String)->Bool {
        handle=path.withCString{fly_open($0)}
        return handle != nil
    }
    deinit {if let h=handle{fly_close(h)}}
    func coordinates()->[V]{
        guard let h=handle else{return []}
        var xyz=[Float](repeating:0,count:3)
        return (0..<139255).map{ i in
            _=fly_position(h,Int32(i),&xyz)
            return V(xyz[0],xyz[1],xyz[2])
        }
    }
    func reset(){if let h=handle{fly_reset(h)}}
    func solve(_ input:FlyDrive,_ n:Int,_ wantDots:Bool)->(FlyActivity,[Int],Float){
        var a=FlyActivity();var firing=[Int]()
        let begin=ProcessInfo.processInfo.systemUptime
        if let h=handle{
            fly_advance(h,input,Int32(n),&a)
            if wantDots && a.active>0 {
                let count=Int(fly_firing(h,&active,139255))
                firing=active.prefix(count).map(Int.init)
            }
        }
        return (a,firing,Float((ProcessInfo.processInfo.systemUptime-begin)*1000))
    }
}
final class FlyBrain {
    private let worker=FlyWorker()
    private let queue=DispatchQueue(label:"local.xingya.flywire",qos:.userInitiated)
    var enabled = !UserDefaults.standard.bool(forKey:"flyDisabled")
    private(set) var ready=false
    private var pending=false,failed=false,resting=false,loadedPoints=false
    private var lastStep:G=0,lastMouse=P.zero,lastImpact:G = -10,lastLook:G = -10
    private var nextSurvey:G=0,deadline:G=0,inspectUntil:G=0,quietSince:G=0,reportTime:G=0
    private var state=0,side=0,epoch=0,selected=0,leftSum=0,rightSum=0,remaining=0
    private var activity=FlightReadout()
    private(set) var feedback=AfferentBridge()
    var summary:String {
        let condition=available ? "在线":(!enabled ? "已暂停":failed ? "数据校验失败":"待机或加载中")
        return "果蝇网络"+condition+"。姿态 "+bodyStatus+"。最近100毫秒内模拟放电的不同细胞 "+String(activity.active)+" 个。左足、右足本次接入以来触地 "+String(feedback.leftEvents)+"、"+String(feedback.rightEvents)+" 次。"
    }
    func reafference(left:Bool=false,right:Bool=false,edge:Int=0){
        guard available,feedback.contact(left,right,edge) else{return}
        quietSince=0
        if state==0 {
            if edge != 0 {lastCue="边界触碰 · AN_multi_63"}
            else{lastCue=(left && right ? "双足":left ? "左足":"右足")+"着地 · AN_multi_10"}
        }
    }
    private var bodyStatus="静立",lastCue="等待视觉信号"
    private(set) var gaze:Float=0,alert:Float=0
    var inspect:Bool {now()<inspectUntil}
    private(set) var walkingIntent:(Int,Float)?
    var available:Bool {ready && enabled && !resting}
    var onChange:()->Void={}
    let monitor=NeuralPanel()
    init(){
        let path=resourceURL.deletingLastPathComponent().appendingPathComponent("FAFB783.bin").path
        queue.async { [weak self] in
            guard let self=self else{return}
            let ok=self.worker.load(path)
            DispatchQueue.main.async {
                self.ready=ok;self.failed = !ok;self.nextSurvey=now()+1.6
                self.lastCue=ok ? "等待视觉信号":"连接表缺失或校验未通过"
                self.present(true);self.onChange()
            }
        }
    }
    func regions(_ cord:SpinalCord,_ show:Bool,force:Bool=false){
        guard monitor.visible else{return}
        activity.descending=cord.descending;activity.ascending=cord.ascending;activity.nervesShown=show
        present(force)
    }
    func show(near r:R){
        monitor.show(near:r);present(true)
    }
    func toggle(){
        enabled.toggle();UserDefaults.standard.set(!enabled,forKey:"flyDisabled")
        clear();present(true);onChange()
    }
    func cancelPlan(){
        if state>=3{state=0;deadline=0}
        walkingIntent=nil
    }
    func takeIntent()->(Int,Float)?{defer{walkingIntent=nil};return walkingIntent}
    private func clear(){
        epoch+=1;state=0;gaze=0;alert=0;deadline=0;inspectUntil=0;walkingIntent=nil
        activity=FlightReadout();feedback=AfferentBridge();quietSince=0;lastStep=0;selected=0;remaining=0;lastCue="等待视觉信号"
        queue.async { [worker] in worker.reset() }
    }
    private func present(_ force:Bool=false){
        guard monitor.visible else{return}
        if !loadedPoints && ready{
            loadedPoints=true
            queue.async{[weak self] in
                guard let self=self else{return}
                let pts=self.worker.coordinates()
                DispatchQueue.main.async {self.monitor.setPositions(pts)}
            }
        }
        let t=now()
        guard force || t-reportTime>=0.052 else{return}
        reportTime=t
        activity.footLeft=feedback.footLeft;activity.footRight=feedback.footRight;activity.reverse=feedback.reverse
        activity.wingLeft=feedback.motorL;activity.wingRight=feedback.motorR
        activity.running=available
        activity.note=failed ? "连接表缺失或校验未通过":(!enabled ? "神经活动已暂停":(!ready ? "校验中 · 首次载入约一秒":(resting ? "星芽正在待机":lastCue)))
        activity.status=bodyStatus
        monitor.update(activity,enabled:enabled)
    }
    // State 1 is a visual target, 2 an expanding object, 3–5 a two-stage
    // exploratory trial. State transitions never write a motor channel directly.
    func stimulus(_ signal:Int,inspector:Bool=false){
        guard available else{return}
        let t=now()
        if inspector {inspectUntil=t+1.35;cancelPlan();lastMouse=NSEvent.mouseLocation}
        feedback.opticMotion(signal==2 ? 0:signal)
        if signal==2 {
            state=2;lastImpact=t;deadline=t+(inspector ? 0.16:0.094)
            lastCue="接近刺激 · LC4 / LPLC2"
        }else{
            state=1;side=signal;lastLook=t;deadline=t+(inspector ? 0.56:0.23)
            lastCue=side<0 ? "左侧目标 · LC10a":"右侧目标 · LC10a"
        }
        lastStep=t-0.021;quietSince=0
    }
    func seek(_ direction:Int){
        guard available,!inspect,state<2,alert<0.25 else{return}
        feedback.opticMotion(direction)
        side=direction;state=3;selected=0;leftSum=0;rightSum=0;remaining=100
        lastCue="探索方向 · LC10a";walkingIntent=nil;lastStep=now()-0.021;quietSince=0
    }
    func scene(_ t:G,_ dt:Float,_ pos:P,_ nearX:G,_ nearY:G,_ idle:Bool,_ rest:Bool,_ status:String){
        bodyStatus=status
        if resting != rest {resting=rest;clear();present(true)}
        guard available else{lastMouse=pos;return}
        feedback.decay(dt)
        alert*=exp(-dt*4.8)
        gaze*=exp(-dt*1.55)
        let delta=hypot(pos.x-lastMouse.x,pos.y-lastMouse.y)
        let before=hypot(nearX-(pos.x-lastMouse.x),nearY-(pos.y-lastMouse.y))
        let radius=hypot(nearX,nearY)
        if !inspect && lastMouse != .zero {
            if radius<145 && before-radius>max(20,G(dt)*770) && t-lastImpact>1.8 {
                cancelPlan();stimulus(2)
            }else if state==0 && delta>4 && t-lastLook>0.28 && abs(nearX)>19 {
                stimulus(nearX<0 ? -1:1)
            }else if state==0 && idle && t>nextSurvey {
                nextSurvey=t+G.random(in:4.4...8.5)
                let choose=abs(nearX)>58 && radius<550 ? (nearX<0 ? -1:1):(sin(t*0.83)>0 ? 1:-1)
                stimulus(choose)
                lastCue="环顾 · LC10a"
            }
        }
        lastMouse=pos
        if (state==1 || state==2) && t>deadline {state=0}
        if state==0 && !feedback.active && quietSince>0 && t-quietSince>0.28 && activity.active==0 {
            if lastCue != "等待视觉信号" {lastCue="等待视觉信号";activity.latency=0;present(true)}
            if t-reportTime>0.32{present()}
            return
        }
        if state==0 && quietSince==0 && !feedback.injecting {quietSince=t}
        guard !pending,t-lastStep>=0.015 else{return}
        var steps=max(8,min(22,Int(((t-lastStep)*500).rounded())))
        lastStep=t
        var drive=FlyDrive()
        if state==1 || state==3 {
            if side<0{drive.targetL=20}else{drive.targetR=20}
        }else if state==2{drive.loomingL=10;drive.loomingR=10}
        if state==3 || state==4 {steps=min(steps,remaining)}
        if state==5 {drive.travelL=32;drive.travelR=32;steps=10}
        feedback.inject(&drive,steps)
        let work=(drive,steps,monitor.visible),revision=epoch,trial=state
        pending=true
        queue.async{[weak self] in
            guard let self=self else{return}
            let (a,ids,latency)=self.worker.solve(work.0,work.1,work.2)
            DispatchQueue.main.async {
                self.pending=false
                guard revision==self.epoch,self.available else{return}
                self.receive(a,ids,latency,trial,work.1)
            }
        }
    }
    private func receive(_ a:FlyActivity,_ ids:[Int],_ ms:Float,_ trial:Int,_ steps:Int){
        feedback.read(a)
        activity.wingCount=Int(a.wingL+a.wingR)
        let l=Int(a.dLeft),r=Int(a.dRight),go=Int(a.walkLeft+a.walkRight),danger=Int(a.giantLeft+a.giantRight)
        let lNorm=min(1,Float(l)/4),rNorm=min(1,Float(r)/3)
        activity.left=lNorm;activity.right=rNorm
        activity.walk=min(1,Float(go)/2);activity.alarm=min(1,Float(danger)/12)
        activity.spikes=Int(a.spikes);activity.active=Int(a.active);activity.latency=ms;activity.firing=ids
        if (trial==1 || trial==3 || trial==0) && l+r>0 {
            let target=Float(r-l)/Float(max(1,r+l))
            gaze+=(target-gaze)*(1-exp(-Float(steps)*0.037))
        }
        if danger>=6 && (trial==2 || (trial==0 && now()-lastImpact<0.3)) {alert=max(alert,activity.alarm)}
        if trial==state {
            if state==3{
                leftSum+=l;rightSum+=r;remaining-=steps
                if remaining<=0 {
                    selected=leftSum==rightSum ? 0:(leftSum>rightSum ? -1:1)
                    if selected==0 {state=0;lastCue="无偏向 · 等待下次探索"}
                    else{state=4;remaining=50;lastCue="转向读出 · DNa02"}
                }
            }else if state==4{
                remaining-=steps
                if remaining<=0 {state=5;lastCue="步行脉冲 · LC9"}
            }else if state==5{state=6;remaining=50}
            else if state==6 {
                remaining-=steps
                if go>0 && selected != 0 {
                    walkingIntent=(selected,min(1,0.36+0.23*Float(go)+0.018*Float(abs(leftSum-rightSum))))
                    state=0;lastCue="步行读出 · DNp09"
                }else if remaining<=0 {state=0;lastCue="未达到步行阈值"}
            }
        }
        present()
    }
}
