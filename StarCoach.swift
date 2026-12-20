import AppKit
import simd

/// In-memory experiment on a simulated external effect. The arm retains its
/// own learned joint model. This additional model never reads the wind field,
/// camera frames, transcripts, a user's documents or a global cursor.
final class StarCoach {
    private unowned let app:Companion
    private var panel:StarRoom?
    private var field:StarField?
    private(set) var course:StarCourse
    private(set) var flight:StarFlight?
    private(set) var state=StarRoomState()
    private(set) var preparing=false
    private(set) var autonomous=false
    private(set) var lastRun:G = -1000
    private(set) var lastSide:Bool?
    private(set) var lastChange=false
    private(set) var influencedByBrain=false
    private(set) var influencedByFly=false
    private var changedAt=0
    private var permittedIdle=false
    private var lastPaint:Double = -100
    private var seedIndex:UInt64=0
    private var clearing=false
    private var generated=0
    var engaged:Bool {preparing || flight != nil}
    var visible:Bool {panel?.visible==true}
    var liveStatus:String {
        if preparing {return "正在搭建手臂模型"}
        if flight != nil {return "送星星回家 · 已试"+String(state.attempts)+"笔"}
        return ""
    }
    init(_ owner:Companion){
        app=owner
        let qa=owner.pet?.testing==true
        course=StarCourse(modelSeed:qa ? 855534:UInt64.random(in:1...UInt64.max),
                          windSeed:qa ? 60742914:UInt64.random(in:1...UInt64.max))
        state.target=course.target
    }
    private func seed()->UInt64{
        seedIndex &+= 1
        return app.pet.testing ? (341267111 &+ seedIndex &* 73951):UInt64.random(in:1...UInt64.max)
    }
    func view()->StarRoom {
        if let panel {return panel}
        let room=StarRoom(state:state){[weak self] command in self?.handle(command)}
        room.onClose={ [weak self] in self?.stop() }
        panel=room;return room
    }
    func show(){
        let window=view();window.update(state)
        if app.pet.testing {return}
        if !app.pet.panel.isVisible {app.pet.home()}
        window.show(near:app.pet.panel.frame)
    }
    func hide(){stop();panel?.hide()}
    private func publish(){
        if visible || app.pet.testing {panel?.update(state)}
    }
    private func notice(_ word:String,phase:StarRoomPhase?=nil){
        if let phase {state.phase=phase}
        state.notice=word;publish()
    }
    func handle(_ request:StarRoomAction){
        if case .stop=request {stop();return}
        guard !engaged else{return}
        switch request {
        case .stop:break
        case .start:_=begin()
        case .clear:clear()
        case .changeWind:changeWind()
        case .inertia(let on):mode(on)
        case .choose(let position):
            if course.choose(position) {
                sync();permittedIdle=false
                notice("新目的地选好了。开始后，我会用手指试着推动星星。",phase:.idle)
            }else{notice("这里太靠近星星了，试试再远一点的位置。")}
        }
    }
    private func sync(){
        state.inertia=course.inertia
        state.star=course.star;state.target=course.target;state.history=course.trail
        state.predicted=nil;state.attempts=course.attempts
        state.examples=course.mind.learned;state.error=course.predictionError
    }
    private func newTarget(){
        let brain=app.pet.cortex,fly=app.pet.fly
        let rates=brain.available ? brain.last.rates:[]
        let h=fly.available ? fly.gaze:0
        influencedByBrain=rates.count>=95 && rates.contains(where:{$0.isFinite && $0>0})
        influencedByFly=fly.available && h.isFinite
        let right=influencedByFly ? Double(max(-1,min(1,h))):0
        var a=0.0,b=0.0
        if influencedByBrain {
            let top=max(0.001,rates.filter{$0.isFinite}.max() ?? 0.001)
            let i=(generated*19+3)%95,j=(generated*29+37)%95
            if rates[i].isFinite {a=Double(max(0,min(1,rates[i]/top)))}
            if rates[j].isFinite {b=Double(max(0,min(1,rates[j]/top)))}
        }
        generated+=1
        let rotation=Double(generated)*2.39996323+1.05*a+0.63*right
        let size=0.47+0.23*b
        for k in 0...3 {
            let angle=rotation+Double(k)*Double.pi/2
            let p=size*StarVector(cos(angle),sin(angle))
            if (course.star-p).starLength>0.45 && course.choose(p){break}
        }
        sync()
    }
    /// The two environments have independent measurement histories. Switching
    /// is allowed only between gestures and never launches an idle trial.
    private struct StoredField {
        var course:StarCourse
        var state:StarRoomState
        var lastSide:Bool?
        var generated:Int
        var changed:Bool
        var brain:Bool
        var fly:Bool
    }
    private var otherField:StoredField?
    var hasOtherExperience:Bool { (otherField?.course.mind.learned ?? 0)>0 }
    func mode(_ inertia:Bool) {
        guard !engaged,course.inertia != inertia else{return}
        let previously=otherField
        otherField=StoredField(course:course,state:state,lastSide:lastSide,
            generated:generated,changed:lastChange,brain:influencedByBrain,fly:influencedByFly)
        if let old=previously,old.course.inertia==inertia {
            course=old.course;state=old.state;lastSide=old.lastSide
            generated=old.generated;lastChange=old.changed
            influencedByBrain=old.brain;influencedByFly=old.fly
        }else {
            course=StarCourse(modelSeed:seed(),windSeed:seed(),inertia:inertia)
            state=StarRoomState();lastSide=nil;lastChange=false;generated=0
            influencedByBrain=false;influencedByFly=false
        }
        permittedIdle=false;lastPaint = -100
        state.inertia=inertia;sync()
        let learned=course.mind.learned
        let title=inertia ? "惯性星风":"普通星风"
        let message=learned>0 ? "切回"+title+"，恢复了 "+String(learned)+" 次反馈。" :
            (inertia ? "上一笔也会影响下一笔。我会比较几种解释。":"每一笔独立推动星星。可以在圆里选个目的地。")
        notice(message)
    }
    func clearBoth(){
        clear();otherField=nil;app.experience.clear([.star,.inertia])
        if course.inertia {
            mode(false);otherField=nil
        }
    }
    func timeExplanation(_ en:Bool)->String {
        guard case .temporal(let model)=course.mind else {
            return en ? "In ordinary wind each stroke acts on its own. Choose Inertia on the star map to let the previous stroke affect the next one.":"普通星风下每笔独立。把星图切到惯性模式，上一笔才会影响下一笔。"
        }
        guard model.learned>=5 else{
            return en ? "I need a few more strokes to compare the current movement with the effects of earlier ones.":"我还在收集反馈，想分清这一笔和之前几笔各有多大影响。"
        }
        let weights=model.distribution
        let choices:[(Lag,String,String)]=[
            (.instant,"只看这一笔","the current gesture alone"),
            (.action,"也看上一笔手势","the previous gesture"),
            (.observation,"也看星星上次的位移","the star's last displacement"),
            (.fading,"也看逐渐消退的动作痕迹","a fading memory of earlier gestures"),
            (.delayed,"也看前两笔中的第一笔","the gesture two strokes back")]
        var favorite=choices[0]
        for item in choices.dropFirst() where (weights[item.0] ?? 0)>(weights[favorite.0] ?? 0){favorite=item}
        let pct=Int((100*(weights[favorite.0] ?? 0)).rounded())
        return en ? "I compared five explanations across \(model.learned) observations. The one using \(favorite.2) currently has \(pct)% of the prediction weight." :
            "我用 \(model.learned) 次反馈比较了五种预测方法。目前「\(favorite.1)」的权重最高，占 \(pct)%。这个比例还会变。"
    }
    func changeWind(){
        guard !engaged else{return}
        course.switchWind(seed())
        if course.reached {newTarget()}
        sync();permittedIdle=false
        state.notice="星风换了。我保留了之前的经验，试过才知道还管不管用。"
        state.phase = .idle;publish()
    }
    func clear(){
        clearing=true;stop();clearing=false
        app.experience.clear([course.inertia ? .inertia:.star])
        course=StarCourse(modelSeed:seed(),windSeed:seed(),inertia:course.inertia)
        generated=0;state=StarRoomState();lastSide=nil
        permittedIdle=false;lastChange=false;lastRun = -1000;influencedByBrain=false;influencedByFly=false
        sync();notice("已清空当前模式的星风经验。其他练习不受影响。",phase:.idle)
    }
    func trainingCancelled(){
        guard preparing else{return}
        preparing=false;autonomous=false;permittedIdle=false
        notice("试练已停止，没有加入新的星风经验。",phase:.stopped)
    }
    func stop(){
        guard engaged else{return}
        permittedIdle=false
        if preparing {
            trainingCancelled()
            if app.armLesson.learning {app.armLesson.stopTraining()}
        }
        if let running=flight {
            if app.pet.reach.learned === running.motion {app.pet.halt()}
            else {running.cancel()}
        }
    }
    var free:Bool {
        guard let pet=app.pet else{return false}
        return !engaged && !app.pathStudio.engaged && !app.armLesson.learning && app.armLesson.readyToPerform &&
            !pet.reach.engaged && !pet.nap && !app.objectStudy.visible && !app.strokes.visible &&
            !app.rewards.active && !app.pairs.active
    }
    func eligible(_ t:G)->Bool{
        permittedIdle && !visible && !engaged && course.reached && course.totalGoals>0 &&
        app.armLesson.hasWeights && t-lastRun>600 && free
    }
    @discardableResult func begin(independent:Bool=false)->Bool{
        guard free,let pet=app.pet else{
            if !independent && !engaged {notice("请先切到全身，起身、收剑，并结束其他练习。",phase:.failed)}
            return false
        }
        if independent && (!app.armLesson.hasWeights || visible || app.ear.active || app.sight.enabled || !permittedIdle){return false}
        if !independent {
            app.mind?.dismissInvitation();app.mind?.stopPresentation();app.mind?.motionPrediction.interrupt()
            app.strokes.cancelCamera();app.objectStudy.abortForMovement();app.choices.cancel()
            app.context.reset();app.taste.reset();app.signals.reset();app.lastDemonstration=nil
            app.lastCommandAt=now();app.revision+=1;pet.cortex.engage()
        }
        pet.halt()
        if !pet.testing && !pet.panel.isVisible {pet.home()}
        if course.reached {newTarget()}
        autonomous=independent;permittedIdle=false
        guard app.armLesson.hasWeights else{
            preparing=true
            notice("我先在独立的虚拟骨架上试动手臂，再试着推动星星。",phase:.training)
            let started=app.armLesson.startTraining{ [weak self] ok in
                guard let self,self.preparing else{return}
                self.preparing=false
                if ok && self.free {_=self.startFlight()}
                else{self.autonomous=false;self.notice("还没准备好。请检查站姿并重试。",phase:.failed)}
            }
            if !started {trainingCancelled()}
            return started
        }
        return startFlight()
    }
    private func startFlight()->Bool {
        let pet=app.pet!
        let signal=pet.cortex.drive.gaze+(pet.fly.available ? pet.fly.gaze*0.32:0)
        let left=lastSide.map{!$0} ?? (signal.isFinite ? signal>=0:true)
        guard let model=app.armLesson.calibration?.model,
              let current=StarFlight(course,left:left,avatar:pet.body,ink:pet.reach.ink,map:model,reflex:app.armLesson.reflex)
        else{autonomous=false;notice("我还没找到够得着的起点。",phase:.failed);return false}
        if field==nil {field=StarField(pet.body)}
        flight=current;lastSide=left;lastChange=false
        changedAt=course.mind.resets;lastPaint = -100
        current.update={ [weak self] f,step in self?.observe(f,step:step) }
        current.didFinish={ [weak self] f in self?.settle(f) }
        pet.halt();pet.reach.followLearned(current.motion)
        lastRun=now()
        observe(current,step:true)
        return true
    }
    private func observe(_ path:StarFlight,step:Bool){
        guard flight === path else{return}
        let data=path.course
        field?.draw(left:path.left,star:path.current,target:data.target,predicted:path.targetPrediction,
                    progress:path.phase,hit:data.reached,time:path.elapsed)
        if step {course=data;lastChange=course.mind.resets>changedAt}
        guard step || path.elapsed-lastPaint>=0.083 else{return}
        lastPaint=path.elapsed
        state.star=path.current;state.target=data.target;state.predicted=path.targetPrediction
        state.attempts=data.attempts;state.error=data.predictionError;state.history=data.trail;state.examples=data.mind.learned
        if step {
            if data.reached {
                notice("到星环了。我在把手收回来。",phase:.aiming)
            }else if data.lastEvent == .changed {
                notice(data.inertia ? "复核后预测还是偏了，我要重新估计。":"再试也偏向同一侧。我开始按新反馈重学。",phase:.adapting)
            }else if path.next?.intent == .verify {
                notice("和预想差得有些远。我会再试一笔，检查是否只是偶然。",phase:.adapting)
            }else if path.next?.intent == .aim {
                notice(data.inertia ? "我也考虑了之前的动作，再用这一笔验证。":"我先算出能把星星推向目标的手势，再看实际落点。",phase:.aiming)
            }else {
                notice(data.mind.learned==0 ? "我还不知道星星会怎么动，先试一个方向。":"我正在挑有助于分辨方向和力度的手势。",phase:.exploring)
            }
        }else{publish()}
    }
    private func settle(_ path:StarFlight){
        guard flight === path else{return}
        let independent=autonomous
        field?.clear();flight=nil;autonomous=false
        course=path.course;lastRun=now();sync()
        lastChange=course.mind.resets>changedAt
        if !path.motion.aborted && !clearing {
            app.experience.record(course.inertia ? .inertia:.star,independent:independent,success:path.successful,
                count:course.attempts,error:course.distance,changed:lastChange)
        }
        permittedIdle=path.successful && !clearing
        if path.successful {
            var text="送到了，共 "+String(course.attempts)+" 笔。"
            text += lastChange ? "我发现了变化，重新学会了怎么推。":"再选个目的地，我可以用上刚才的经验。"
            notice(text,phase:.success)
        }else if path.motion.aborted {
            notice("已停下。只保留之前完整做完的手势。",phase:.stopped)
        }else{notice(path.reason.isEmpty ? "没能继续，稍后可以重试。":path.reason+"。",phase:.failed)}
    }
    func explain(_ english:Bool)->String {
        if preparing {return english ? "I'm learning how my arm moves before I try to move the star.":"我想先知道肩肘怎么动，才好用食指推星星。"}
        if let current=flight {
            if current.next?.intent == .verify {
                return english ? "That landed far from my prediction. I'll repeat the gesture to find out why.":"咦，这次的落点和我预想的差很多。我再试一笔，看看是不是规律真的变了。"
            }
            if lastChange && current.next?.intent == .probe {
                return english ? "The mismatch happened again. I'll learn how my gestures affect the star in this new wind.":"相似的动作又偏了。我在根据新的反馈重学怎么推。"
            }
            if current.next?.intent == .aim {
                if course.inertia {return timeExplanation(english)}
                if current.course.oldExperience>0 && !lastChange {
                    return english ? "I can use what I learned from the last target. I'll predict where the star will land, then check where it actually goes.":"我在用上次的经验。我先预测星星会停在哪儿，再核对落点。"
                }
                return english ? "I picked a gesture I think will push the star closer to its ring.":"我选了一个预计能把星星推近目标的手势，现在要验证它。"
            }
            return english ? "I'm trying different directions to learn where the star will go.":"我还不知道星星会往哪儿走。我先试几种动作，看看食指动过以后，星星实际落在哪里。"
        }
        if course.reached && state.phase == .success {
            let d=String(format:"%.3f",course.distance)
            let msg=english ? "The star reached the ring in "+String(course.attempts)+" gestures. The final gap was "+d+" in my map.":"我用了 "+String(course.attempts)+" 笔把星星送进星环，和环心还差 "+d+" 个星图单位。"
            return msg+(lastChange ? (english ? " I detected a change and relearned the response.":"我发现作用方向变了，重新学了一遍。"):"")
        }
        if course.mind.learned>0 {
            return english ? "I have "+String(course.mind.learned)+" observations from completed gestures. I'll use them on the next target.":"我有 "+String(course.mind.learned)+" 次完整手势的反馈，可以用它们预测下一次落点。"
        }
        return english ? "I can learn to move the star by comparing each gesture with where it lands.":"我会试着移动手指，看看星星落在哪里，再学怎么把它送进星环。"
    }
}
