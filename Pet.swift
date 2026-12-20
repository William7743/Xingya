import Cocoa
import SceneKit
func now()->G {G(ProcessInfo.processInfo.systemUptime)}
func fit(_ origin:P,_ size:NSSize,_ rect:R)->P {P(x:max(rect.minX,min(rect.maxX-size.width,origin.x)),y:max(rect.minY,min(rect.maxY-size.height,origin.y)))}
class Pet:NSView {
    let body=Avatar(),stage=FramePumpSurface(frame:.zero),fly=FlyBrain()
    lazy var boneView=SkeletonDisplay(body)
    lazy var wings=StarWings(body)
    var wingsEnabled = !UserDefaults.standard.bool(forKey:"noWings")
    var latchedTracks=Set<Int>()
    var showWings:Bool {wingsEnabled && !examining}
    func showFeathers(_ flag:Bool){
        wingsEnabled=flag
        UserDefaults.standard.set(!flag,forKey:"noWings")
        wings.hidden = !showWings
        if !portraitMode {resize()}
    }
    func unpinWings(){
        wings.set(left:nil,right:nil)
        if !wingsEnabled {showFeathers(true)}
        bounce()
    }
    lazy var motor=EmbodiedMotor(body)
    var duetBodyExit:DuetBodyCoordinator?
    lazy var rest=RestPose(body)
    lazy var sword=Swordplay(body)
    lazy var hands=GoalSolver(body)
    lazy var signs=SignPerformance(body)
    var whenInterruptingSigns:(()->Void)?
    lazy var handExit=HandInterruptTransition(body)
    lazy var reach=ReachGuidance(body)
    var diagnosticPointer:P?
    private var priorityArms:Bool {arms.active || sword.engaged || rest.engaged || examining}
    private func interrupt(_ next:Score?=nil){
        whenInterruptingSigns?()
        if signs.active {signs.transfer()}
        let keys=Set(next?.tracks.map{$0.key} ?? [])
        let immediate=priorityArms || !keys.isDisjoint(with:["drawblade","slash","recline"])
        var active=hands.strengths.map{$0>0.005}
        if reach.learned?.involvesBothHands == true {active=[true,true]}
        else if reach.arm.engaged || reach.learned != nil {active[reach.hand.rawValue]=true}
        if reach.engaged {reach.stop(immediate:true)}
        handExit.begin(affected:active,
                       replacing:HandInterruptTransition.armsControlled(by:keys),priority:immediate)
    }
    var onPose:((Frame)->Void)?
    let cortex=RegionalController()
    let arms=ArmDemonstration()
    var observingLesson:()->Bool={false}
    var canInitiate:()->Bool={true}
    var plannedExploration=false
    func explore(_ preferred:Int){
        guard wandering && !reach.engaged && !portraitMode && !examining && !nap && !drag && live==nil && !rest.engaged && !sword.engaged,
              let area=panel.screen?.visibleFrame else{return}
        let left=panel.frame.minX-area.minX,right=area.maxX-panel.frame.maxX
        let direction=left<90 ? 1:right<90 ? -1:preferred
        if fly.available {fly.seek(direction);nextWalk=now()+4}
        else {launchWalk(direction,max(0.38,cortex.drive.movement),frame.height/2.038,area.minX+7,area.maxX-frame.width-7,now())}
    }
    var anotherPanel:()->R?={nil}
    var conversation:()->Bool={false}
    private var orientAt:G = -42,fastLook:Float=0
    private var previousFaceAt:G = -60,lastRetreat:G = -60
    func sound(_ amount:Float){
        guard !nap else{return}
        let t=now()
        if t-cortex.heardAt>0.39 {orientAt=t;fastLook=0}
        cortex.hear(amount)
        if !busy && live==nil && !drag && !examining {goal=nil;nextWalk=max(nextWalk,t+6)}
    }
    func see(_ sample:VisionSample){
        let t=now(),last=cortex.sense
        cortex.see(sample,t)
        let seen=cortex.sense
        guard !nap && !drag && !examining && !fly.inspect && !cortex.testing else{return}
        if seen.hasFace {
            if seen.approach>0.66 && t-lastRetreat>1.8 {
                fly.stimulus(2);lastRetreat=t
            }else if t-previousFaceAt>0.47 && (!last.hasFace || abs(seen.x-last.x)>0.089 || t-previousFaceAt>2.3) && abs(seen.x)>0.11 {
                fly.stimulus(seen.x<0 ? -1:1);previousFaceAt=t
            }
        }
    }
    func opticalChange(_ x:Float,_ strength:Float){
        guard !nap && !busy && !drag && !examining && live==nil && strength>0.19 else{return}
        let t=now()
        if t-orientAt>0.43 && t-cortex.heardAt>0.22 {
            orientAt=t;fastLook=limit(-x,-1,1)
            cortex.motion(fastLook,strength,t)
        }
    }
    func neuralSignal(_ v:Int){
        guard cortex.enabled else{return}
        nap=false
        if !busy && live==nil {goal=nil;velocity=0;nextWalk=now()+8}
        cortex.probe(v)
    }
    lazy var nerves=NerveDisplay(body)
    var overlay=false,inspectionMode=0
    var mouth:()->SpeechPose={SpeechPose()}
    var facialAttention:()->(listening:Float,query:Float)={(0,0)}
    var learningFace=LearningExpression()
    private(set) var eyeGlobes:EyeGlobeStudy?
    var independentEyes = !UserDefaults.standard.bool(forKey:"disableGlobeGaze")
    private(set) var facialResponse:FacialResponse?
    private var edgeLatch=false,lastWithdrawal:G = -10
    var showNerves:Bool {overlay || inspectionMode==1}
    func toggleNerves(){
        overlay.toggle()
        nerves.visible(showNerves)
        fly.regions(motor.cord,showNerves,force:true)
        if !panel.isVisible {home()}
    }
    var examining=false,displayAngle:Float=0
    var glance:Float=0
    var cueState:String {
        if nap{return "待机"}
        if drag{return "拖动"}
        if reach.engaged {return reach.description}
        if sword.engaged {return sword.actionLabel}
        if rest.engaged && !rest.actionLabel.isEmpty {return rest.actionLabel}
        if observingLesson() {return "观察双臂示范"}
        if arms.playing {return "回放学到的动作"}
        if live != nil{return "执行动作"}
        if busy{return "处理任务"}
        if fly.alert>0.32{return "避让"}
        if goal != nil{return velocity<0 ? "向左走":"向右走"}
        if abs(fly.gaze)>0.25{return fly.gaze<0 ? "看左侧":"看右侧"}
        return "静立"
    }
    func inspectBones(_ mode:Int){
        inspectionMode=mode;examining=mode != 0
        if examining {halt();rest.reset();wings.retract(0);nap=false;body.focus(false)}
        if !examining {displayAngle=0}
        boneView.mode(mode);nerves.visible(showNerves);wings.hidden = !showWings
    }
    func signal(_ value:Int){
        guard fly.enabled else{return}
        nap=false
        if !busy && live==nil {goal=nil;velocity=0;nextWalk=now()+8}
        fly.stimulus(value,inspector:true)
    }
    var canWander:()->Bool={true}
    var speaking:()->Bool={false}
    var wandering = !UserDefaults.standard.bool(forKey:"noWander")
    var goal:G?,lastTick=now(),nextWalk=now()+10,clock:Float=0,velocity:G=0,angle:Float=0,phase:Float=0
    private var plannedGoals=Set<String>()
    var live:Score? { didSet{ plannedGoals=Score.goalKeys.intersection(live?.tracks.map{$0.key} ?? []) } }
    var started=now(),frameData=Frame(),walkIndex=0,scriptPace:G=0,ambience=now()+6
    var circuit=Orientation()
    func halt(){
        learningFace.clear();interrupt()
        arms.stop();rest.stop();sword.stop();fly.cancelPlan();live=nil;velocity=0;goal=nil;nextWalk=now()+25;last=now();angle=0
    }
    func refine(_ fresh:Score){
        guard let old=live else{return}
        if plannedGoals != Score.goalKeys.intersection(fresh.tracks.map{$0.key}) {interrupt(fresh)}
        let oldWalk=old.tracks.first{$0.key=="walk"}
        let newWalk=fresh.tracks.first{$0.key=="walk"}
        if let w=newWalk,let old=oldWalk,walkIndex>0,w.a != old.a,let end=goal,let bounds=panel.screen?.visibleFrame {
            let shift=G(w.a-old.a)*2.2*frame.height/2.038
            goal=max(bounds.minX+7,min(bounds.maxX-frame.width-7,end+shift))
        }
        latchedTracks.removeAll();live=fresh
        sword.begin(fresh);rest.begin(fresh)
    }
    func play(_ code:String){
        guard let script=Score(code) else{halt();return}
        interrupt(script)
        arms.stop()
        let flying=script.tracks.contains{Score.wingPoses.contains($0.key) || Score.wingFlaps.contains($0.key)}
        if flying && !wingsEnabled {showFeathers(true)}
        latchedTracks.removeAll()
        let needsRoom=script.tracks.contains{["recline","drawblade","slash","walk","jump","spin"].contains($0.key)}
        if portraitMode && (flying || needsRoom) {UserDefaults.standard.set(false,forKey:"portraitMode");resize()}
        if script.tracks.contains(where:{$0.key=="recline" && $0.a>0}) {sword.stop()}
        rest.begin(script)
        let recover=rest.amount>0 && rest.target==0 && !script.tracks.contains{$0.key=="recline"} ? 1.51*rest.amount:0
        sword.begin(script)
        fly.cancelPlan();live=script;started=now()+G(recover);nap=false;last=now();walkIndex=0;goal=nil;velocity=0
        nextWalk=now()+G(script.duration)+19
        if !panel.isVisible {home()}
    }

    let halo=Halo()
    


    let panel=NSPanel(contentRect:R(x:0,y:0,width:178,height:370),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    var click:()->Void={},moved:()->Void={},menuAction:()->Void={}
    var tool=false,busy=false,drag=false,over=false,nap=false
    var last=now(),jump:G = -10,down=P.zero,start=P.zero
    override var isFlipped:Bool {true}
    let testing:Bool
    init(testing:Bool=false) {
        self.testing=testing
        super.init(frame:panel.contentView!.bounds)
        // Contact solvers use the original rig. Only the rendered skin
        // gets four extra brow and cheek influences.
        facialResponse=FacialResponse(body)
        eyeGlobes=EyeGlobeStudy(body)
        if !independentEyes {eyeGlobes?.update(Frame(t:0),enabled:false)}
        panel.isOpaque=false;panel.backgroundColor = .clear;panel.hidesOnDeactivate=false
        panel.hasShadow=false;panel.level = .floating;panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        let base=NSView(frame:bounds);base.wantsLayer=true
        panel.contentView=base;halo.frame=bounds;halo.autoresizingMask=[.width,.height];base.addSubview(halo)
        wantsLayer=true;autoresizingMask=[.width,.height];base.addSubview(self)
        stage.frame=bounds;stage.autoresizingMask=[.height,.width]
        stage.backgroundColor = .clear;stage.scene=body.scene
        stage.antialiasingMode = .multisampling2X
        stage.rendersContinuously=false;stage.preferredFramesPerSecond=30
        addSubview(stage)
        panel.isReleasedWhenClosed=false
        panel.title="星芽 · 人体联动";toolTip="点我聊天 · 拖动换位置 · 右键看菜单"
        resize()
        if testing {return}
        let timer=Timer(timeInterval:1/60,repeats:true){[weak self] _ in self?.tick()}
        RunLoop.main.add(timer,forMode:.common)
    }
    required init?(coder:NSCoder){fatalError()}
    func resize(){
        if portraitMode {rest.reset();wings.retract(0)}
        let pref=UserDefaults.standard.integer(forKey:"humanHeight")
        let h=G(pref == 0 ? 370:pref)
        let width=h*(portraitMode ? 1.19:wingsEnabled ? 1.36:0.793)
        wings.hidden = !showWings
        body.focus(portraitMode);body.setPortraitLighting(portraitMode)
        halt()
        let r=R(x:panel.frame.minX,y:panel.frame.minY,width:width,height:h)
        panel.setFrame(r,display:true);frame=R(origin:.zero,size:r.size);home()
    }
    func home(){
        guard !testing else{return}
        guard let f=NSScreen.main?.visibleFrame else{return}
        let pos=UserDefaults.standard.string(forKey:"position").map{NSPointFromString($0)} ?? P(x:f.maxX-frame.width-36,y:f.minY+26)
        let dest=NSScreen.screens.first{$0.visibleFrame.contains(P(x:pos.x+92,y:pos.y+92))}?.visibleFrame ?? f
        panel.setFrameOrigin(fit(pos,frame.size,dest)); panel.orderFrontRegardless();moved()
    }
    func tick(at simulatedTime:G?=nil){
        guard panel.isVisible || testing else{return}
        let t=simulatedTime ?? now(),dt=min(0.045,t-lastTick)
        if nap && t-lastTick<0.076 {return}
        let orienting = !nap && !drag && !examining && live==nil && t>=orientAt && t-orientAt<0.25
        if dt<0.029 && !reach.engaged && !handExit.engaged && !signs.active && live==nil && goal==nil && !rest.moving && !over && !busy && !orienting && !arms.active {return}
        arms.advance(t,Float(dt))
        lastTick=t;clock+=Float(dt)
        let quietDisplay = cortex.requested==24320 && !nap && !over && !drag && !examining && !rest.engaged && !sword.engaged &&
            abs(velocity)<0.1 && t-jump>0.7 && !observingLesson() && !showNerves && !fly.monitor.visible &&
            !cortex.panel.visible && !cortex.testing && !cortex.sense.hasFace && !conversation() && !speaking() &&
            t-cortex.heardAt>1 && t-cortex.lastSeen>1 && t-orientAt>0.6 &&
            abs(fly.gaze)<0.045 && fly.alert<0.025
        let fps=(live != nil || reach.engaged || handExit.engaged || signs.active || goal != nil || rest.moving || busy || orienting || arms.active) ? 60:(nap ? 12:quietDisplay ? 24:30)
        if stage.preferredFramesPerSecond != fps {stage.preferredFramesPerSecond=fps}
        let mouse=testing ? (diagnosticPointer ?? panel.frame.origin):NSEvent.mouseLocation,dx=mouse.x-panel.frame.midX,dy=mouse.y-panel.frame.midY
        let lying=G(rest.cameraMix)
        let areaH=frame.height*(0.46-0.247*lying)
        let areaW=min(frame.width*0.48,frame.height*((portraitMode ? 0.43:0.22)+0.263*lying))
        let yDist=abs(dy+frame.height*0.144*lying)
        over=abs(dx)<areaW && yDist<areaH
        if over && !nap {last=t}
        let silhouette=portraitMode ? 0.46:live==nil ? 0.196:0.29
        let passThrough = !drag && (abs(dx)>min(frame.width*0.489,(G(silhouette)+0.289*lying)*frame.height) || yDist>areaH+0.023*frame.height)
        if panel.ignoresMouseEvents != passThrough { panel.ignoresMouseEvents=passThrough }
        guard let screen=panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else{return}
        let range=screen.insetBy(dx:7,dy:3)
        var maxX=max(range.minX,range.maxX-frame.width),minX=range.minX
        // Keep the avatar in the available lane when the brain inspector is open.
        // Moving the inspector remains a user-controlled action.
        if let box=fly.monitor.screenRect ?? cortex.panel.screenRect ?? anotherPanel(),box.maxY>panel.frame.minY && box.minY<panel.frame.maxY {
            let gap:G=6
            if panel.frame.midX>box.midX {
                minX=min(maxX,max(minX,min(box.maxX+gap,panel.frame.minX)))
            }else{
                maxX=max(minX,min(maxX,max(box.minX-frame.width-gap,panel.frame.minX)))
            }
            if let g=goal {goal=max(minX,min(maxX,g))}
        }
        let step=frame.height/2.038
        let auto=wandering && !reach.engaged && !arms.active && !observingLesson() && canInitiate() && !rest.engaged && !sword.engaged && !examining && !busy && !drag && !nap && !portraitMode && !over && canWander() && !speaking()
        fly.scene(t,Float(dt),mouse,dx,dy,auto && goal==nil && live==nil,nap,cueState)
        let commanded=live != nil || signs.active || reach.engaged || arms.active || rest.moving || (sword.engaged && !sword.carrying)
        cortex.step(t,Float(dt),mouse:mouse,relative:P(x:dx,y:dy),fly:fly,motor:motor,frame:frameData,
                    manual:commanded,moving:goal != nil,conversation:conversation(),speaking:speaking(),task:busy,canExplore:auto,nap:nap)
        let neural=cortex.drive
        if !auto && live==nil {goal=nil;velocity=0;nextWalk=t+9;ambience=t+14;fly.cancelPlan()}
        if auto && live==nil && fly.feedback.reverse>0.13 && t-lastWithdrawal>1.3 && goal==nil {
            let direction=fly.feedback.edgeSign
            let aim=panel.frame.minX-G(direction)*step*(0.17+0.16*G(fly.feedback.reverse))
            goal=max(minX,min(maxX,aim));scriptPace=step*0.54
            lastWithdrawal=t;nextWalk=t+9
        }
        if (fly.alert>0.57 || neural.brake>0.64 || neural.retreat>0.40) && live==nil {goal=nil;velocity=0;nextWalk=max(nextWalk,t+3);fly.cancelPlan()}
        if (!plannedExploration || !cortex.available) && auto && neural.brake<0.42 && live==nil && goal==nil && t>=nextWalk && t-last>6 && !fly.inspect {
            let x=panel.frame.minX
            let direction=x<minX+150 ? 1:x>maxX-150 ? -1:(sin(clock*0.46)+0.23*fly.gaze+0.38*neural.gaze>0 ? 1:-1)
            if fly.available {
                fly.seek(direction)
                nextWalk=t+3.5
            }else if !fly.enabled {
                launchWalk(direction,0.5,step,minX,maxX,t)
            }
        }
        if let (dir,v)=fly.takeIntent(),auto && live==nil && goal==nil && !fly.inspect {
            launchWalk(dir,v,step,minX,maxX,t)
        }
        if auto && live==nil && goal==nil && t>ambience && t-last>4 && t<nextWalk-3 && !fly.inspect {
            glance=0.6*fly.gaze+0.21*sin(clock*1.27)
            ambience=t+G.random(in:6...13)
        }
        glance*=exp(-Float(dt)*1.18)
        let elapsed=Float(t-started)
        if let score=live {
            for (i,w) in score.tracks.enumerated() where w.t<=elapsed && Score.wingPoses.contains(w.key) && !latchedTracks.contains(i) {
                if w.n==0 {wings.pin(w.key,w.a)}
                latchedTracks.insert(i)
            }
            let walks=score.tracks.filter{$0.key=="walk"}
            while walkIndex<walks.count && walks[walkIndex].t<=elapsed {
                let w=walks[walkIndex];walkIndex+=1
                let x=panel.frame.minX
                goal=min(maxX,max(minX,x+G(w.a)*step*2.2))
                scriptPace=min(step*1.48,max(step*0.35,abs(goal!-x)/G(w.d)*1.33))
            }
            if elapsed>=score.duration && goal==nil {live=nil}
        }
        if drag || nap || portraitMode {goal=nil}
        var desired:G=0
        if let x=goal {
            let distance=x-panel.frame.minX
            if abs(distance)<1.5 {goal=nil;velocity=0}
            else {desired=(distance>0 ? 1:-1)*min(scriptPace,sqrt(2*step*4.8*abs(distance)))}
        }
        if live==nil {desired*=G(motor.cord.pace*(1+0.16*neural.movement-0.32*neural.brake))}
        let dtf=Float(dt)
        let heading:Float=desired==0 ? 0 : (desired>0 ? 1.37:-1.37)
        let attentionTurn:Float = live == nil && !reach.engaged && goal==nil && !nap && !examining ? (fly.gaze*0.145+neural.gaze*0.274):0
        angle=circuit.turn(angle,heading+attentionTurn,dtf)
        if abs(heading-angle)>0.6 {desired=0}
        velocity+=max(-step*4.8*dt,min(step*4.8*dt,desired-velocity))
        if abs(velocity)>0.1 && !drag {
            var diff=velocity*dt
            if let x=goal,abs(diff)>abs(x-panel.frame.minX){diff=x-panel.frame.minX}
            let x=max(minX,min(maxX,panel.frame.minX+diff))
            phase+=Float(abs(x-panel.frame.minX)/step)*pi/0.366
            panel.setFrameOrigin(P(x:x,y:panel.frame.minY));moved()
            if x==minX || x==maxX {goal=nil;velocity=0}
        }
        let onLeft=panel.frame.minX<=minX+1.6,onRight=panel.frame.minX>=maxX-1.6
        if (onLeft || onRight) && !edgeLatch && !drag && !nap && !examining && (frameData.speed>0.05 || abs(desired)>0.5) {
            fly.reafference(edge:onLeft ? -1:1)
        }
        edgeLatch=onLeft || onRight
        var f=frameData
        f.t=clock;f.dt=dtf;f.stride=phase;f.face=angle+displayAngle
        let smooth:Float=1-exp(-12*dtf)
        f.speed+=(min(1,Float(abs(velocity)/step/0.5))-f.speed)*smooth
        let focus=circuit.attend(Float(dx),Float(dy),dtf,over || busy)
        let gazeD=max(215,hypot(dx,dy))/G(focus)
        let rawFocus=Float(dx/gazeD)
        let mixture:Float = fly.available ? (fly.inspect ? 1:0.80):0
        let intent=live==nil ? fly.gaze:0
        let sensing=cortex.sense
        let facePresent=sensing.hasFace && !cortex.testing && !fly.inspect
        let independent=live==nil && !reach.engaged && !drag && !examining && !nap
        let neuralMix:Float=cortex.available && independent && !fly.inspect ? (cortex.testing ? 1:facePresent ? 0.79:min(0.82,0.25+neural.hold*0.82)):0
        let ordinary=rawFocus*(1-mixture)+intent*mixture+glance
        // Sudden unilateral population activity can orient the gaze before
        // slower integration catches up. Explicit actions retain priority.
        let react=independent && !fly.inspect && !signs.active && !arms.active && !sword.engaged && !rest.engaged && !handExit.engaged
        let impulse=react ? neural.impulse:VisualImpulse.Response()
        let goalGaze=impulse.target(neural.gaze)
        let perceptual=facePresent ? goalGaze*0.72+0.28*sensing.x:goalGaze
        let onset:Float=independent ? exp(-Float(max(0,t-orientAt))*5.7):0
        let canExpect=independent && !facePresent && !fly.inspect && !over && !busy && !arms.active && !rest.engaged && !sword.engaged && goal==nil && !speaking() && canInitiate() && fly.alert<0.08 && abs(intent)<0.12
        let anticipated:Float=canExpect ? cortex.expectation(at:t):0
        let baseLook=ordinary*(1-neuralMix)+perceptual*neuralMix+anticipated
        let look=limit(baseLook*(1-onset)+onset*fastLook,-1,1)
        let lookStep=impulse.weight>0 ? impulse.blend(dtf):smooth
        f.dx+=((nap || examining ? 0:look)-f.dx)*lookStep
        let startled:Float = independent ? max(fly.alert,neural.retreat):0
        f.alert+=(startled-f.alert)*(1-exp(-dtf*20))
        let vertical=facePresent ? sensing.y*0.82:Float(dy/gazeD)
        f.dy+=((vertical*(1-onset)+0.18*onset)*(nap || examining || fly.inspect || cortex.testing ? 0:1)-f.dy)*smooth
        f.work+=((busy ? (tool ? 1:0.73):0)-f.work)*smooth
        f.sleep+=((nap ? 1:0)-f.sleep)*smooth
        f.talk+=((speaking() ? 1:0)-f.talk)*smooth
        let speech=mouth()
        f.articulation=speech.jaw;f.mouthRound=speech.round;f.mouthWide=speech.wide
        let keys=Set(f.values.keys).union(live?.tracks.map{$0.key} ?? [])
        for k in keys where k != "walk" {
            let target=live?.value(k,elapsed) ?? 0
            if k=="spin" {f.values[k]=target}
            else {f.values[k]=f[k]+(target-f[k])*(1-exp(-23*dtf))}
            if target==0 && abs(f[k])<0.00004 {f.values.removeValue(forKey:k)}
        }
        let feedback=Float(max(0,1-(t-jump)/0.55))
        f.values["grin"]=max(f["grin"],feedback*0.74)
        f.values["nod"]=max(f["nod"],0.25*sin(feedback*pi))
        frameData=f
        SCNTransaction.begin();SCNTransaction.animationDuration=0;SCNTransaction.disableActions=true
        let manual=live != nil || signs.active || reach.engaged || arms.active || rest.engaged || sword.engaged
        var planned=f
        let grade = (examining || nap || drag || rest.engaged || sword.engaged) ? Float(0):learningFace.value(at:t)
        if grade>0 {planned.values["grin"]=max(planned["grin"],grade)}
        if independent && !rest.engaged && !sword.engaged {
            let attentive=neural.affinity
            planned.values["grin"]=max(planned["grin"],min(0.49,attentive*(0.17+sensing.smile*0.48)))
            planned.values["tilt"]=planned["tilt"]+0.111*attentive*sin(clock*1.39)+0.095*onset
            planned.values["neck"]=planned["neck"]+0.32*onset+0.18*neural.hold
            planned.values["nod"]=planned["nod"]-0.15*onset-0.061*attentive
        }
        if reach.engaged {
            if priorityArms || nap || drag || portraitMode {reach.stop(immediate:true)}
            else {planned=reach.prepare(planned,mouse:mouse,bounds:panel.frame,at:t)}
        }
        let coordinator=(reach.learned as? TwinFlight)?.coordination as? DuetBodyCoordinator
        if let coordinator {
            duetBodyExit=coordinator
        }else if let exit=duetBodyExit {
            if !exit.handoffFinished && !reach.engaged && !priorityArms && !nap && !drag &&
               !portraitMode && !examining && !rest.engaged && !sword.engaged {
                let explicit=Set(live?.tracks.map{$0.key} ?? [])
                planned=exit.releaseInto(planned,preserving:explicit)
            }else{duetBodyExit=nil}
            if exit.handoffFinished {duetBodyExit=nil}
        }
        let plan=sword.prepare(rest.prepare(planned,elapsed),elapsed)
        let dedicated=priorityArms
        if dedicated {handExit.clear()}else{handExit.prepare()}
        // Authority over the arms alone must not pin the eyelids open.
        // Reserve the complete score for explicit blinks, including the rest
        // intervals between two requested winks.
        motor.eyes.coordinatedLids = live?.tracks.contains {
            $0.key=="eyes" || $0.key=="lwink" || $0.key=="rwink"
        } != true
        motor.eyes.holdBlink=sword.cutting
        signs.prepare()
        let posed=motor.step(plan,feedback:fly.feedback,manual:manual,still:examining || drag || rest.amount>0.24,post:{ pose in
            self.hands.apply(pose,plannedGoalKeys:self.plannedGoals)
            if !dedicated {
                if self.reach.arm.engaged {self.reach.arm.apply(pose)}
                self.handExit.apply(dt:pose.dt)
                self.reach.learned?.apply(pose)
            }
            self.signs.apply(pose,canSign:!dedicated && self.live==nil && !self.reach.engaged && !self.drag && !self.nap && !portraitMode)
            self.sword.apply(pose)
            self.rest.apply(pose)
            if self.arms.active && self.live==nil && !self.rest.engaged && !self.sword.engaged && !self.examining {self.arms.apply(self.body)}
        })
        coordinator?.observe(body,posed,motor.balance)
        if reach.art != nil || reach.learned != nil {reach.observe()}
        let expression=facialAttention()
        facialResponse?.update(posed,cues:.init(thinking:posed.work,puzzled:max(expression.query,-grade),
            listening:max(expression.listening,independent ? 0.62*neural.hold:0),heard:onset),
            enabled:!examining && !nap)
        // Match eye rotation to the real fingertip while the hand is drawing.
        let tipAim=reach.learned?.aim ?? (reach.art?.writing == true && reach.arm.following ? body.torso.simdConvertPosition(reach.arm.reached,to:nil):nil)
        eyeGlobes?.update(posed,worldTarget:tipAim,enabled:independentEyes && !examining)
        if showWings {
            wings.retract(rest.wingFade)
            if rest.wingFade<1 {wings.update(posed,signalL:fly.feedback.wingLeft,signalR:fly.feedback.wingRight,alert:fly.alert,manual:manual)}
        }
        if examining {boneView.follow(posed)}
        else if !portraitMode {
            rest.frame(posed,aspect:Float(frame.width/frame.height),sword:sword.focus,winged:showWings)
        }
        let activity=motor.cord
        if !nap && !drag && !rest.engaged {fly.reafference(left:activity.strikes.left,right:activity.strikes.right)}
        if showNerves {nerves.update(descending:activity.descending,ascending:activity.ascending)}
        if fly.monitor.visible {fly.regions(activity,showNerves)}
        SCNTransaction.commit()
        onPose?(posed)
        let hideHalo=portraitMode || (rest.amount>0.21 && rest.amount<0.73)
        if halo.isHidden != hideHalo {halo.isHidden=hideHalo}
        halo.update(rest.amount>=0.73 ? 5:nap ? 3:busy ? 4:0,bounds.size)
        stage.requestFrame()
    }
    private func launchWalk(_ dir:Int,_ activation:Float,_ step:G,_ minX:G,_ maxX:G,_ t:G){
        let x=panel.frame.minX
        let distance=step*(0.78+G(activation)*0.72)
        let dest=max(minX,min(maxX,x+G(dir)*distance))
        if abs(dest-x)>step*0.2 {
            goal=dest;scriptPace=step*(0.48+G(activation)*0.32)
            last=t;nextWalk=t+G.random(in:20...41);ambience=t+9
        }else{nextWalk=t+4}
    }
    func bounce(_ mood:String="idle"){last=now();jump=now();nap=false;nextWalk=now()+12}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override func mouseDown(with e:NSEvent){halt();down=NSEvent.mouseLocation;start=panel.frame.origin;drag=false;bounce()}
    override func mouseDragged(with e:NSEvent){
        let p=NSEvent.mouseLocation,dx=p.x-down.x,dy=p.y-down.y
        if hypot(dx,dy)>3 {drag=true}
        if drag,let f=(NSScreen.screens.first{$0.frame.contains(p)} ?? panel.screen)?.visibleFrame {
            panel.setFrameOrigin(fit(P(x:start.x+dx,y:start.y+dy),frame.size,f)); moved()
        }
    }
    override func mouseUp(with e:NSEvent){ if drag {UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin),forKey:"position")}else{click()};drag=false}
    override func rightMouseDown(with e:NSEvent){menuAction()}
}

/// Finite, low-amplitude facial response to actual feedback. A small
/// amplitude increase follows a correction after a wrong guess.
struct LearningExpression {
    private(set) var began:G = -100
    private var strength:Float=0
    mutating func mark(positive:Bool,corrected:Bool,at t:G){
        guard t.isFinite else{return}
        began=t
        strength=positive ? (corrected ? 0.73:0.54):(-0.64)
    }
    mutating func clear(){began = -100;strength=0}
    func value(at t:G)->Float{
        let age=t-began
        guard age>=0 && age<1.65 else{return 0}
        let attack=Float(min(1,age/0.14)),fade=Float(max(0,min(1,(age-0.24)/1.41)))
        return strength*attack*attack*(3-2*attack)*(1-fade*fade*(3-2*fade))
    }
}
