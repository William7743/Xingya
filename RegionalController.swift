import Cocoa

/// The worker owns the only mutable handle. It performs complete 2 ms LIF
/// steps and the appropriate trained readout, never waiting on the render queue.
final class RegionalWorker {
    private var net:UnsafeMutableRawPointer?
    private var impulse=VisualImpulse()
    private var compartments=false
    private var intentTrace=[Float](repeating:0,count:95)
    private var focus:Int?
    private var buffer=[CortexCellSample](repeating:CortexCellSample(),count:50)
    private let predictor=anticipation_create()
    private var areas=[CortexRegion](repeating:CortexRegion(),count:Int(cortex_count()))
    struct Packet {
        var report=CortexReport(),intent=TrainedIntent(),regions=[CortexRegion]()
        var rates=[Float]()
        var samples=[CortexCellSample]()
        var impulse=VisualImpulse.Response()
        var observing:Int?
        var ms:Float=0,bytes:UInt64=0,steps:Int=0
        var forecast=AnticipationReport(),complete=false
    }
    func setup(_ size:Int,_ seed:UInt32=91,compartments:Bool=false)->Bool {
        if let net=net {cortex_close(net)}
        anticipation_reset(predictor)
        net=cortex_create(UInt32(size),96,seed)
        self.compartments=compartments;focus=nil;impulse=VisualImpulse()
        intentTrace=[Float](repeating:0,count:95)
        guard let handle=net else{return false}
        if compartments && cortex_set_compartments(handle,1) != 1 {
            cortex_close(handle);net=nil;return false
        }
        return true
    }
    func solve(_ input:CortexInput,_ steps:Int,display:Bool,continuous:Bool=true,observe:Int?=nil)->Packet {
        var out=Packet()
        guard let net=net else{return out}
        let start=ProcessInfo.processInfo.systemUptime
        if compartments && observe != focus {
            let result=cortex_watch_cell(net,Int32(observe ?? -1),-1)
            focus=result<0 ? nil:observe
        }
        cortex_step(net,input,Int32(steps),&out.report)
        if let r=focus {
            out.observing=r
            let used=cortex_cell_samples(net,&buffer,50)
            out.samples=Array(buffer.prefix(Int(used)))
        }
        let count=Int32(areas.count)
        if cortex_regions(net,&areas,count)==count {
            out.rates=areas.map(\.activity)
            if compartments {
                _=cortex_cell_intent(areas,count,Int32(steps),&intentTrace,95,&out.intent)
                out.impulse=impulse.observe(areas,steps,out.intent.attentionR-out.intent.attentionL)
            }else{_=cortex_trained_intent(areas,count,&out.intent)}
            if continuous {
                out.complete=anticipation_observe(predictor,areas,count,0.002*Float(steps),&out.forecast)==1
            } else {anticipation_discontinuity(predictor)}
        }else{anticipation_discontinuity(predictor)}
        if display {out.regions=areas}
        out.bytes=cortex_bytes(net)+anticipation_bytes(predictor);out.steps=steps
        out.ms=Float(1000*(ProcessInfo.processInfo.systemUptime-start))
        return out
    }
    func forgetForecast(){anticipation_reset(predictor)}
    func reset(){
        forgetForecast();impulse=VisualImpulse();intentTrace=[Float](repeating:0,count:95)
        if let net=net {cortex_reset(net)}
    }
    deinit {anticipation_close(predictor);if let net=net {cortex_close(net)}}
}
private struct AnatomicalLinks:Decodable {
    struct Link:Decodable {let a:Int,b:Int,weight:Float}
    let edges:[Link]
}

// Only compact observations cross the sensory boundary. Neither camera images
// nor audio buffers, transcript strings, identities or file paths are features.
struct SenseField {
    var at:G = -100,face:Float=0,x:Float=0,y:Float=0,approach:Float=0
    var smile:Float=0,mouth:Float=0,gesture:String="",gestureEvidence:Float=0
    var hasFace:Bool {face>0.24}
    mutating func see(_ sample:VisionSample,at t:G){
        let fresh=t-at>0.76
        at=t
        if let rect=sample.face,sample.faceConfidence>0.24 {
            let direction=limit(Float(0.5-rect.midX)*2.25,-1,1)
            let height=limit(Float(rect.midY-0.46)*2,-0.85,0.85)
            let k:Float=fresh || !hasFace ? 1:0.43
            x+=(direction-x)*k;y+=(height-y)*k
            face=limit(Float(sample.faceConfidence),0,1)
            approach=limit(Float(sample.approaching),0,1)
            smile=limit(Float(sample.smile ?? 0),0,1)
            mouth=limit(Float(sample.speechActivity ?? 0),0,1)
        }else{
            face*=0.44;approach=0;smile*=0.4;mouth*=0.47
        }
        if let g=sample.handGesture,sample.handConfidence>0.54 {
            if gesture != g.rawValue || fresh {gestureEvidence=0}
            gesture=g.rawValue
            gestureEvidence=min(1,gestureEvidence+0.32*Float(sample.handConfidence))
        }else{
            gestureEvidence*=0.58
            if gestureEvidence<0.2 {gesture=""}
        }
    }
    mutating func expire(_ t:G){if t-at>0.85 && (face>0 || !gesture.isEmpty) {self=SenseField()}}
}
struct NeuralDrive {
    var impulse=VisualImpulse.Response()
    var gaze:Float=0,hold:Float=0,brake:Float=0,movement:Float=0,retreat:Float=0,affinity:Float=0,speech:Float=0
    init(){}
    init(_ s:RegionalWorker.Packet){
        impulse=s.impulse
        let q=s.intent,r=s.report
        let learned=q.attentionR-q.attentionL
        let reflex=r.eyeR-r.eyeL
        let mixed=0.76*learned+0.24*reflex
        gaze=limit(mixed,-1,1)
        retreat=limit(0.73*q.retreat+0.27*r.alert,0,1)
        affinity=limit(0.84*q.social+0.16*r.social,0,1)
        hold=limit(0.82*q.hold+0.18*r.hold,0,1)
        speech=q.speech
        movement=limit(0.81*q.movement+0.19*r.movement,0,1)
        brake=max(retreat,0.60*r.brake,0.72*affinity)
    }
}
final class RegionalController {
    let panel=CortexPanel()
    private var worker=RegionalWorker()
    private let queue=DispatchQueue(label:"local.xingya.cortex",qos:.userInitiated)
    private(set) var compartments = !UserDefaults.standard.bool(forKey:"pointCortex")
    private(set) var enabled = !UserDefaults.standard.bool(forKey:"cortexPaused")
    private(set) var ready=false,failed=false,requested=24320,busy=false,epoch=0
    private(set) var sense=SenseField()
    private(set) var drive=NeuralDrive(),last=RegionalWorker.Packet(),observation=CortexInput()
    private(set) var lastSeen:G = -50,heardAt:G = -60,userAt:G = -60
    private(set) var mode="载入神经元",updates=0,missed=0
    private var panelAt:G = -1,ranAt:G = -1,resting=false
    private var meter:Float=0,reward:Float=0
    private var gazeDirection:Float=0,novel:Float=0,loom:Float=0
    private var previousMouse=P.zero,lastMovement:G = -70,probeAt:G = -70,test=0
    private var fingerL:Float=0,fingerR:Float=0
    private(set) var armL:Float=0,armR:Float=0
    private var warm:Float=0,forecastAt:G = -20
    private(set) var prediction=GazePrediction()
    private var predictionEpoch:UInt64=0
    func forgetPrediction(){
        predictionEpoch &+= 1
        prediction=GazePrediction();forecastAt = -20
        let w=worker;queue.async{w.forgetForecast()}
    }
    // Deliberately bypass NeuralDrive and the reward policy. Prediction can
    // only change eye/head aim slightly in a gap between actual stimuli.
    func expectation(at t:G)->Float {
        guard available,!testing,!sense.hasFace,t-heardAt>0.2,t-lastMovement>0.16,
              max(abs(drive.gaze),drive.retreat,observation.loom)<0.18,
              max(observation.visualL,observation.visualR,observation.sound)<0.26 else{return 0}
        return prediction.bias(age:Float(t-forecastAt))
    }
    private var readyObservers=[()->Void]()
    var changed:()->Void={}
    var sample:((RegionalWorker.Packet)->Void)?
    var available:Bool {enabled && ready && !resting}
    var testing:Bool {now()-probeAt<1.5}
    var summary:String {
        guard available else{return failed ? "区域神经仿真未加载。":"区域神经仿真休息中。"}
        let n=last.report
        let cell=compartments ? "分区计算树突输入、胞体和轴突起始段":"单点计算膜电位"
        return "仿生模型由95个脑区、\(n.cells)个合成脉冲神经元组成，\(cell)。受训读出当前为\(mode)。它调节行为，不处理语言含义。"
    }
    init(size:Int?=nil){
        panel.switchModel={ [weak self] in self?.setCompartments(true) }
        panel.refreshMode={ [weak self] in self?.present(true) }
        let saved=UserDefaults.standard.integer(forKey:"neuralScale")
        select(size ?? (saved==24320 ? saved:48640),remember:false)
    }
    func setCompartments(_ value:Bool,remember:Bool=true){
        guard value != compartments else{return}
        compartments=value
        if remember {UserDefaults.standard.set(!value,forKey:"pointCortex")}
        select(requested,remember:false);changed()
    }
    func select(_ requestedCells:Int,remember:Bool=true){
        requested=requestedCells==48640 ? 48640:24320
        if remember {UserDefaults.standard.set(requested,forKey:"neuralScale")}
        epoch+=1
        let revision=epoch,n=requested,work=RegionalWorker(),separate=compartments
        panel.cells.clear();probeAt = -70;warm=0;armL=0;armR=0
        worker=work;ready=false;failed=false;busy=false
        last=RegionalWorker.Packet();drive=NeuralDrive();prediction=GazePrediction();forecastAt = -20
        mode="准备区域网络";present(true)
        queue.async { [weak self] in
            let success=work.setup(n,compartments:separate)
            let labels=(0..<Int(cortex_count())).map{String(cString:cortex_label(Int32($0)))}
            let url=resourceURL.deletingLastPathComponent().appendingPathComponent("HumanAtlas/atlas.json")
            var links=[CortexLink]()
            if let data=try? Data(contentsOf:url),let atlas=try? JSONDecoder().decode(AnatomicalLinks.self,from:data){
                links=atlas.edges.map{CortexLink(a:$0.a,b:$0.b,weight:$0.weight)}
            }
            let packet=work.solve(CortexInput(),10,display:true,continuous:false)
            DispatchQueue.main.async {
                guard let self=self,self.epoch==revision else{return}
                self.failed = !success;self.ready=success;self.last=packet
                self.mode=success ? "静息":"模拟器载入失败"
                self.panel.configure(labels,packet.regions,links)
                self.ranAt = -1;self.present(true);self.changed()
                let callbacks=self.readyObservers;self.readyObservers=[]
                for cb in callbacks {cb()}
            }
        }
    }
    func toggle(){
        panel.cells.clear();probeAt = -70;armL=0;armR=0
        enabled.toggle();UserDefaults.standard.set(!enabled,forKey:"cortexPaused")
        drive=NeuralDrive();warm=0;prediction=GazePrediction();forecastAt = -20
        if ready {
            epoch+=1;busy=false
            let w=worker;queue.async{w.reset()}
        }
        present(true);changed()
    }
    func see(_ observation:VisionSample,_ time:G){
        let old=sense
        sense.see(observation,at:time)
        if sense.hasFace {lastSeen=time}
        if (!old.hasFace && sense.hasFace) || abs(sense.x-old.x)>0.15 {novel=1}
        if sense.approach>0.52 {loom=max(loom,sense.approach)}
    }
    func forgetSight(){sense=SenseField();lastSeen = -50}
    func motion(_ x:Float,_ strength:Float,_ time:G){
        gazeDirection=x;lastMovement=time;novel=max(novel,min(1,strength));ranAt = -1
    }
    func hear(_ amount:Float=1){
        if now()-heardAt>0.33 {ranAt = -1}
        meter=max(meter,limit(amount,0,1));heardAt=now();userAt=heardAt
    }
    func engage(){userAt=now();novel=0.76}
    func reinforce(_ signal:Float){reward=max(reward,limit(signal,0,1))}
    func probe(_ direction:Int){test=direction;probeAt=now();ranAt = -1}
    func show(near box:R,cell:Bool=false){panel.show(near:box,cell:cell);present(true)}
    private func present(_ force:Bool=false) {
        guard panel.visible else{return}
        let t=now()
        guard force || t-panelAt>0.08 else{return}
        panelAt=t
        panel.cells.status(enabled:enabled,detailed:compartments,ready:ready,failed:failed,resting:resting,
                           total:requested,cost:last.ms)
        if panel.showingCell {return}
        if !last.regions.isEmpty {panel.activity(last.regions)}
        panel.update(last.report,ms:last.ms,enabled:enabled,mode:enabled ? (resting ? "待机":mode):"已暂停")
    }
    func step(_ t:G,_ dt:Float,mouse:P,relative:P,fly:FlyBrain,motor:EmbodiedMotor,frame:Frame,manual:Bool,moving:Bool,conversation:Bool,speaking:Bool,task:Bool,canExplore:Bool,nap:Bool){
        sense.expire(t)
        if resting != nap {
            panel.cells.clear();probeAt = -70
            resting=nap;drive=NeuralDrive();ranAt = -1;prediction=GazePrediction();forecastAt = -20
            if ready {epoch+=1;busy=false;let w=worker;queue.async{w.reset()}}
            present(true)
        }
        guard available else{armL=0;armR=0;previousMouse=mouse;return}
        let delta=mouse-previousMouse
        if previousMouse != .zero {
            let radius=hypot(relative.x,relative.y)
            let speed=hypot(delta.x,delta.y)
            let before=hypot(relative.x-delta.x,relative.y-delta.y)
            if speed>4 && abs(relative.x)>18 {
                lastMovement=t
                gazeDirection=limit(Float(relative.x/240),-1,1)
                novel=max(novel,min(1,Float(speed/80)))
            }
            if radius<136 && before-radius>max(27,G(dt)*810) {loom=1}
        }
        previousMouse=mouse
        meter*=exp(-dt*2.25);novel*=exp(-dt*2.5);reward*=exp(-dt*2.55);loom*=exp(-dt*4.1)
        fingerL*=exp(-dt*7);fingerR*=exp(-dt*7)
        if motor.cord.strikes.left {fingerL=1}
        if motor.cord.strikes.right {fingerR=1}
        var input=CortexInput()
        let aim=sense.hasFace ? sense.x : gazeDirection*exp(-Float(max(0,t-lastMovement-0.26))*2.51)
        input.visualL=max(0,-aim);input.visualR=max(0,aim)
        input.novel=novel;input.loom=max(loom,fly.alert*0.66)
        input.sound=meter;input.speaking=speaking ? 0.83:0
        input.task=task ? 0.85:conversation ? 0.18:0
        input.command=manual ? 0.69:0
        let pressure=motor.cord.pressures
        // The previous solved pose reports shoulder, forearm, wrist and finger
        // strain via the spinal sensors. Only the physical motion is observed,
        // never the sign identity, intent logits or game feedback labels.
        let feedback=motor.cord.ascending
        let retention=exp(-min(0.1,max(0,dt))/0.09)
        armL=max(armL*retention,manual ? 0.65*max(feedback[4],feedback[5]):0)
        armR=max(armR*retention,manual ? 0.65*max(feedback[6],feedback[7]):0)
        input.touchL=max(fingerL,pressure.0*frame.speed*0.52,fly.feedback.footLeft,armL)
        input.touchR=max(fingerR,pressure.1*frame.speed*0.52,fly.feedback.footRight,armR)
        input.posture=limit(abs(motor.cord.vestibular)*0.4+abs(frame["lean"])*0.32,0,0.67)
        input.locomotion=frame.speed
        input.explore=canExplore && moving ? 0.47:0
        input.flyL=max(0,-fly.gaze);input.flyR=max(0,fly.gaze)
        input.flyGo=moving ? min(1,frame.speed*0.72+0.16):0
        let presence=max(sense.face*0.49,sense.gestureEvidence*0.78)
        let offered=max(sense.mouth*0.83,meter*0.63)
        input.social=max(presence,offered,0.58*exp(-Float(max(0,t-userAt))*0.78))
        input.effort=min(0.45,motor.cord.arousal*0.37)
        input.predictError=min(1,abs(motor.cerebellar.error)*96)
        input.reward=reward
        let probing=t-probeAt<0.62
        if probing {
            input=CortexInput()
            switch test {
            case 2:input.loom=1
            case 3:input.locomotion=1
            case 4:input.command=1
            case 5:input.locomotion=1;input.command=1
            case 6:input.sound=1
            case 7:input.task=1
            case 8:input.touchL=1
            case 9:input.touchR=1
            case 10:input.touchL=1;input.touchR=1
            case -1:input.visualL=1
            default:input.visualR=1
            }
        }
        observation=input
        let quiet = !probing && !panel.visible && !manual && !moving && !conversation && !task && !speaking && !sense.hasFace && t-lastMovement>1.1 && t-heardAt>1 && abs(fly.gaze)<0.045 && fly.alert<0.025 && max(input.touchL,input.touchR,novel,loom)<0.035
        warm=quiet ? max(0,warm-dt):0.68
        let cadence:G=warm>0 ? 0.023:0.192
        guard !busy,t-ranAt>=cadence else{return}
        // Bound work after a dropped frame. Long quiet periods advance in
        // small batches so the background desktop never accumulates a backlog.
        let wall=ranAt<0 ? G(0.02):min(0.046,t-ranAt)
        let steps=warm>0 ? min(22,max(8,Int((wall*500).rounded()))):10
        let w=worker,revision=epoch,forecastRevision=predictionEpoch,watch=panel.visible,stimulus=input,active=warm>0
        let observer=watch && panel.showingCell && compartments ? panel.cells.region:nil
        let continuous=active && ranAt>0 && t-ranAt<0.18 && !testing && !speaking
        if !continuous {prediction=GazePrediction();forecastAt = -20}
        ranAt=t;busy=true
        queue.async { [weak self] in
            let packet=w.solve(stimulus,steps,display:watch,continuous:continuous,observe:observer)
            DispatchQueue.main.async {
                guard let self=self,self.epoch==revision else{return}
                self.busy=false
                guard self.available else{return}
                self.last=packet;self.drive=NeuralDrive(packet);self.updates+=1
                if active && packet.ms>Float(wall*1000){self.missed+=1}
                let d=self.drive
                self.mode=d.retreat>0.32 ? "趋近预警":d.gaze < -0.23 ? "注意左侧":d.gaze>0.23 ? "注意右侧":d.speech>0.55 ? "对话准备":d.affinity>0.35 ? "关注来人":d.movement>0.24 ? "动作准备":d.hold>0.26 ? "保持注意":"静息"
                if packet.complete && self.predictionEpoch==forecastRevision {
                    self.forecastAt=t;self.prediction=GazePrediction(packet.forecast)
                }
                if self.mode=="静息",abs(self.expectation(at:t))>0.012 {
                    self.mode=self.prediction.direction<0 ? "预期左侧变化":"预期右侧变化"
                }
                if self.panel.visible && self.panel.showingCell,let r=packet.observing {
                    self.panel.cells.append(packet.samples,area:r)
                }
                self.sample?(packet);self.present()
            }
        }
    }
}
private func - (lhs:P,rhs:P)->P{P(x:lhs.x-rhs.x,y:lhs.y-rhs.y)}
