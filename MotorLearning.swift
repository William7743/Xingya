import Foundation

/// Rehearsal is separate from the character in the foreground. Each score is
/// evaluated from a neutral posture on a new body, including the return phase.
final class MotorLearning {
    let trial=SkillTrial(),coach=Astra()
    private let url:URL,saveQueue=DispatchQueue(label:"local.xingya.motorMemory",qos:.utility)
    private var epoch=0
    private(set) var memo:MotorMemo
    private(set) var busy=false,current:PracticeProblem?,baseline:SkillGrade?,best:VerifiedSkill?
    private(set) var stage="等待下一次动作",progress:Float=0,tried=0,origin="",lastError=""
    private(set) var lastAssistance=false,usedCoach=false
    private var lastEvaluations=Set<String>(),generated:String?
    var update:()->Void={}
    var event:(String,String)->Void={_,_ in}
    var completed:((VerifiedSkill?)->Void)?
    var allowModel=true
    var autoAccept=true
    var coachBudget:TimeInterval=60
    var coachForTest:((String,@escaping (String?)->Void)->Void)?
    var quiet:()->Bool={true}
    private var pendingProblem:PracticeProblem?
    private(set) var curiosity=PracticeCuriosity()
    private var measuredChoice:PracticeCuriosity.Opportunity?
    private var choices:[PracticeCuriosity.Opportunity]?
    private var favorite:PracticeCuriosity.Choice?
    private var refreshedAt:TimeInterval = -10_000
    private var offeredGoal:String?
    private var rankTicket:UInt64=0
    private var inFlight=false
    private let backgroundRanking:Bool
    private var retiredThisSession=Set<String>()
    private static let ranking=DispatchQueue(label:"local.xingya.task-selection",qos:.utility)
    private static let foundation:MotorMemo={
        let url=resourceURL.deletingLastPathComponent().appendingPathComponent("Learning/experience-v1.json")
        return MotorMemo.read(url)
    }()
    static var folder:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Xingya/Memory",isDirectory:true)
    }
    init(at file:URL?=nil) {
        let url=file ?? Self.folder.appendingPathComponent("motor-v1.json")
        self.url=url;backgroundRanking=file==nil
        if file==nil && !FileManager.default.fileExists(atPath:url.path) {
            let initial=resourceURL.deletingLastPathComponent().appendingPathComponent("Learning/verified-v1.json")
            memo=Self.foundation.skills.count>=14 ? Self.foundation:MotorMemo.read(initial)
        }else {memo=MotorMemo.read(url)}
        curiosity=PracticeCuriosity.restored(memo.learningHistory)
        prepareChoices()
    }
    // Do not replace or overwrite any user-taught movement, including an
    // earlier but verified version of the same personal skill.
    var missingTraining:[VerifiedSkill] {
        let known=Set(memo.skills.map{$0.problem.id})
        return Self.foundation.skills.filter{!known.contains($0.problem.id)}
    }
    @discardableResult func addTraining()->Int {
        guard !busy,!awaitingChoice else{return 0}
        let incoming=Array(missingTraining.prefix(max(0,36-memo.skills.count)))
        guard !incoming.isEmpty else{return 0}
        memo.skills.append(contentsOf:incoming)
        if let pending=pendingProblem,memo.latest(pending.id) != nil {pendingProblem=nil;offeredGoal=nil}
        invalidateChoices();save()
        stage="已补充 "+String(incoming.count)+" 个训练动作"
        event(stage,"来自这台 Mac 的骨架试做，保留已有个人动作");update()
        return incoming.count
    }
    var latest:VerifiedSkill? {memo.skills.last}
    var awaitingChoice:Bool {
        guard let item=best else{return false}
        return !busy && memo.latest(item.problem.id)?.program != item.program
    }
    var aiOpportunity:Bool {
        let time=Date().timeIntervalSince1970
        return allowModel && !usedCoach && time-memo.lastAttempt>3600*6
    }
    func score(_ habit:String)->Float {memo.habits[habit]?.value ?? 0}
    private func save(){
        if curiosity.totalCompleted>0 {memo.learningHistory=try? JSONEncoder().encode(curiosity)}
        else {memo.learningHistory=nil}
        let snapshot=memo,file=url
        saveQueue.async{[weak self] in
            guard !snapshot.save(file) else{return}
            DispatchQueue.main.async{
                self?.lastError="学习只保留到退出，未能写入本地记忆"
                self?.update()
            }
        }
    }
    func flush(){saveQueue.sync{}}
    /// Only an explicit save or erase request persists the session predictor.
    @discardableResult func storePatterns(_ data:Data?)->Bool {
        guard (data?.count ?? 0)<=160_000 else{return false}
        var copy=memo;copy.motionPatterns=data
        let file=url
        guard saveQueue.sync(execute:{copy.save(file)}) else{return false}
        memo=copy;return true
    }
    func storeGreetingPreference(_ data:Data?){
        guard (data?.count ?? 0)<=32_768 else{return}
        memo.greetingPreference=data;save()
    }
    func rate(_ habit:String,_ reward:Float,explicit:[Float]?=nil){
        if let explicit=explicit,explicit.count==8 && explicit.allSatisfy({$0.isFinite && abs($0)<=0.901}){memo.explicitPreferences=explicit}
        memo.rate(habit,reward);save()
    }
    func skill(for script:String)->String? {
        guard let problem=PracticeProblem.describe(script),problem.simple,
              let entry=memo.latest(problem.id) ?? PracticeProblem.overhead[problem.id],entry.problem.simple,
              let original=Score(script),let learned=Score(entry.problem.script) else{return nil}
        // Explicit speed and combinations remain in the user's control.
        if abs(original.duration-learned.duration)>0.55 {return nil}
        return entry.program
    }
    func program(_ id:String)->String {memo.latest(id)?.program ?? PracticeProblem.overhead[id]?.program ?? PracticeProblem.exercise(id).script}
    func undo() {
        guard !busy,let old=memo.skills.popLast() else{return}
        epoch+=1;lastEvaluations.insert(old.problem.id);retiredThisSession.insert(old.problem.id)
        curiosity.forget(old.problem.id);invalidateChoices()
        best=nil;current=nil;baseline=nil;pendingProblem=nil
        stage="已撤销"+old.problem.title;progress=0
        event(stage,"之后会沿用上一个可用版本");save();update()
    }
    func clear() {
        let attempt=memo.lastAttempt
        cancel();memo=MotorMemo();memo.lastAttempt=attempt;lastEvaluations.removeAll()
        curiosity.reset();retiredThisSession=[];invalidateChoices()
        best=nil;current=nil;baseline=nil;progress=0;stage="学习记录已清除"
        save();update()
    }
    func cancel(){
        if busy,let id=current?.id {retiredThisSession.insert(id)}
        epoch+=1;trial.cancel();coach.cancel();pendingProblem=nil;measuredChoice=nil;offeredGoal=nil
        invalidateChoices()
        if busy {stage="本次练习已停止";progress=0}
        busy=false;autoAccept=true;update()
    }
    /// Called only after a real explicit movement is accepted. Keep a motif
    /// description and numeric performance, never transcripts or camera data.
    func observe(_ code:String){
        guard let p=PracticeProblem.describe(code),p.simple,p.accepts(code),
              !lastEvaluations.contains(p.id),memo.latest(p.id)==nil,PracticeProblem.overhead[p.id]==nil else{return}
        pendingProblem=p;offeredGoal=p.id
    }
    var pending:Bool {pendingProblem != nil}
    func tryPending(){
        guard let work=pendingProblem,!busy else{return}
        pendingProblem=nil;begin(work,requested:false)
    }
    // read() filters invalid entries; adopt() is the only insertion path.
    // Do not reparse scores or build another IK target every attention tick.
    private static let curriculum=["rtolshoulder","ltoforehead","ltorshoulder","rtoforehead","palms","rtochest","ltorhand","rtochin","ltonose","rtohead","ltobelly"]
    private static let extended:[PracticeProblem] = {
        var ids=curriculum
        for place in PracticeProblem.place.keys.sorted() {
            for side in ["l","r"] where place != side+"hand" && place != side+"elbow" {
                let target=side+"to"+place
                if !ids.contains(target){ids.append(target)}
            }
        }
        return ids.map(PracticeProblem.exercise)
    }()
    private func invalidateChoices(){
        rankTicket &+= 1;choices=nil;favorite=nil;refreshedAt = -10_000;inFlight=false
        prepareChoices()
    }
    private func prepareChoices(){
        guard backgroundRanking,!inFlight else{return}
        let learned=memo.skills,ticket=rankTicket
        inFlight=true
        Self.ranking.async{ [weak self] in
            let plan=PracticeCuriosity.opportunities(Self.extended,known:learned)
            DispatchQueue.main.async{
                guard let self,self.rankTicket==ticket else{return}
                self.choices=plan;self.inFlight=false;self.refreshedAt = -10_000
            }
        }
    }
    func prefer(_ id:String,reward:Float){
        guard Self.extended.contains(where:{$0.id==id}) else{return}
        memo.rate("move_"+id,reward);refreshedAt = -10_000;save()
    }
    private func updateChoices(){
        let time=Date().timeIntervalSince1970
        if choices != nil && time>=refreshedAt && time-refreshedAt<4 {return}
        if choices==nil {
            choices=PracticeCuriosity.opportunities(Self.extended,known:memo.skills)
        }
        // User cancellations and undo suppress a task for this entire session.
        // A completed search may retry once after 120 s only if a different
        // validated transfer has become available since the failed search.
        let eligible=(choices ?? []).filter{!retiredThisSession.contains($0.problem.id)}
        var likes=[String:Float]()
        for c in eligible {likes[c.problem.id]=PracticeCuriosity.preference(c.problem.id,ratings:memo.habits)}
        favorite=curiosity.choose(eligible,preferences:likes,at:time,allowAutonomous:true)
        refreshedAt=time
    }
    private var nextUntried:String? {
        updateChoices()
        return favorite?.problem.id
    }
    func rationale(english:Bool)->String {
        if pendingProblem != nil {
            return english ? "You just asked for this move. I want to measure how well I can do it.":"你刚才用到了这个动作，我想先测一测做得怎么样。"
        }
        updateChoices()
        guard let candidate=favorite else{return english ? "I have no untested movement ready.":"暂时没有适合练习的新动作。"}
        if !english {return candidate.reason+"。"}
        if PracticeCuriosity.preference(candidate.problem.id,ratings:memo.habits)>0.35 {return "Your feedback favors this movement."}
        if candidate.transferCount>0 {return "A similar movement passed rehearsal. I can try adapting it."}
        return "I can compare the result with similar movements I have already rehearsed."
    }
    var hasWork:Bool {pendingProblem != nil || (!inFlight && nextUntried != nil)}
    func nextPractice()->PracticeProblem? {
        if let planned=pendingProblem{return planned}
        return nextUntried.map(PracticeProblem.exercise)
    }
    func request(){
        let goal=nextPractice() ?? latest?.problem ?? PracticeProblem.exercise("greet")
        if !busy {pendingProblem=nil;autoAccept=false;begin(goal,requested:true)}
    }
    func begin(_ problem:PracticeProblem,requested:Bool){
        guard !busy,problem.accepts(problem.script) else{return}
        let reason=pendingProblem?.id==problem.id || offeredGoal==problem.id || choices==nil ? nil:(favorite?.problem.id==problem.id ? favorite?.reason:nil)
        measuredChoice=PracticeCuriosity.opportunities([problem],known:memo.skills).first
        offeredGoal=nil
        epoch+=1;let ticket=epoch
        current=problem;busy=true;best=nil;baseline=nil;origin="";lastError=""
        progress=0.04;tried=0;lastAssistance=false;generated=nil
        lastEvaluations.insert(problem.id);refreshedAt = -10_000
        if let reason {event("选择"+problem.title,reason)}
        stage="测量原动作";event("练习"+problem.title,"先测量触碰、平衡和身体相交情况");update()
        trial.evaluate(problem.script,goal:problem.id){ [weak self] grade in
            guard let self,self.epoch==ticket else{return}
            self.baseline=grade;self.progress=0.22
            self.event("原动作 "+Self.percent(grade.score),Self.reason(grade))
            if requested && self.allowModel {
                self.ask(problem,grade,ticket,requested)
                return
            }
            // Measure a prior movement on a fresh body first. Even a strong
            // baseline can improve with a single, very close demonstration.
            let proposals=SkillTransfer.candidates(for:problem,from:self.memo.skills)
            self.transfer(problem,grade,ticket,proposals,0,requested)
        }
    }
    private func transfer(_ task:PracticeProblem,_ baseline:SkillGrade,_ ticket:Int,
                          _ items:[String],_ index:Int,_ requested:Bool){
        guard epoch==ticket else{return}
        guard index<items.count else{
            if baseline.valid && baseline.score>0.81 && !requested {finish(ticket)}
            else if !requested && best==nil && aiOpportunity && !baseline.valid && quiet(){ask(task,baseline,ticket,false)}
            else{search(task,baseline,ticket,nil)}
            return
        }
        let program=items[index]
        stage="经验迁移 · 试做第 "+String(tried+1)+" 版"
        progress=0.235+0.015*Float(index)
        update()
        trial.evaluate(program,goal:task.id){[weak self] grade in
            guard let self,self.epoch==ticket else{return}
            let improved=self.record(task,program,"经验迁移",baseline,grade)
            if improved && grade.score>0.84 {self.finish(ticket)}
            else{self.transfer(task,baseline,ticket,items,index+1,requested)}
        }
    }
    private func record(_ task:PracticeProblem,_ script:String,_ by:String,_ baseline:SkillGrade,_ grade:SkillGrade)->Bool{
        tried+=1
        let candidate=VerifiedSkill(problem:task,program:script,source:by,before:baseline,after:grade)
        let previous=max(best?.after.score ?? 0,memo.latest(task.id)?.after.score ?? 0)
        let improved=candidate.acceptable && grade.score>previous
        if improved {best=candidate;origin=by}
        event(by+" "+Self.percent(grade.score),Self.reason(grade))
        return improved
    }
    private func ask(_ task:PracticeProblem,_ before:SkillGrade,_ id:Int,_ requested:Bool){
        let prompt=task.prompt(before)
        let time=Date().timeIntervalSince1970
        usedCoach=true;memo.assistedDay=Int(time/86400);memo.lastAttempt=time;save()
        stage="请 Codex 设计候选动作";origin="Codex";progress=0.28
        event("请求新解法","只提供动作目标、轨道和试做分数");update()
        var received=false
        let answer:(String?)->Void={ [weak self] script in
            guard let self,self.epoch==id,!received else{return}
            received=true;self.coach.cancel()
            if let code=script,task.accepts(code) {
                self.lastAssistance=true
                self.event("Codex 返回动作","通过范围检查，准备在独立身体上试做")
                self.search(task,before,id,code,includeTransfer:requested)
            }else{
                self.lastError="未收到合格脚本，改用本机几何搜索"
                self.event("改用本机求解",self.lastError);self.search(task,before,id,nil,includeTransfer:requested)
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+coachBudget){[weak self] in
            guard let self,self.epoch==id,self.busy,!received else{return}
            answer(nil)
        }
        if let custom=coachForTest {custom(prompt,answer);return}
        coach.history=[]
        coach.onMotion={ [weak self] script in
            if self?.epoch==id {self?.generated=script}
        }
        coach.finish={ [weak self] _,ok in
            guard let self,self.epoch==id else{return}
            self.coach.history=[];answer(ok ? self.generated:nil)
        }
        coach.send(prompt,false,sol:true)
    }
    private func search(_ task:PracticeProblem,_ before:SkillGrade,_ id:Int,_ suggestion:String?,includeTransfer:Bool=false){
        guard epoch==id else{return}
        var programs=task.alternatives()
        if includeTransfer {programs=SkillTransfer.candidates(for:task,from:memo.skills)+programs}
        if let offered=suggestion {programs.insert(offered,at:0)}
        var tested=Set<String>()
        programs=programs.filter{tested.insert($0).inserted && $0 != task.script}
        test(task,before,id,programs,suggestion,0)
    }
    private func test(_ task:PracticeProblem,_ before:SkillGrade,_ ticket:Int,_ programs:[String],_ model:String?,_ i:Int){
        guard epoch==ticket else{return}
        guard i<programs.count else{finish(ticket);return}
        let script=programs[i]
        let by=script==model ? "Codex":(!task.alternatives().contains(script) ? "经验迁移":"本机搜索")
        stage=by+" · 试做第 "+String(tried+1)+" 版";progress=0.36+0.50*Float(i)/Float(max(programs.count,1))
        update()
        trial.evaluate(script,goal:task.id){ [weak self] grade in
            guard let self,self.epoch==ticket else{return}
            let improved=self.record(task,script,by,before,grade)
            if improved && grade.score>0.84 && (i>=1 || by != "本机搜索"){
                self.finish(ticket)
            }else {self.test(task,before,ticket,programs,model,i+1)}
        }
    }
    func adopt(_ entry:VerifiedSkill){
        guard !busy,entry.acceptable,entry.after.score>(memo.latest(entry.problem.id)?.after.score ?? 0) else{return}
        if let evidence=measuredChoice,evidence.problem.id==entry.problem.id {
            curiosity.observe(evidence,baseline:entry.before,result:entry,at:Date().timeIntervalSince1970,completed:true)
            measuredChoice=nil
        }
        memo.skills.append(entry);invalidateChoices()
        if memo.skills.count>36 {memo.skills.removeFirst(memo.skills.count-36)}
        stage="学会了"+entry.problem.title
        event(stage,Self.percent(entry.before.score)+" → "+Self.percent(entry.after.score)+" · "+entry.source)
        memo.rate("practice",Float(entry.after.score-entry.before.score));save();update()
    }
    func finish(_ ticket:Int){
        guard epoch==ticket else{return}
        busy=false;progress=1
        if let evidence=measuredChoice,let before=baseline,before.frames>0,autoAccept || best==nil {
            curiosity.observe(evidence,baseline:before,result:best,at:Date().timeIntervalSince1970,completed:true)
            refreshedAt = -10_000
            if best==nil {save()}
            measuredChoice=nil
        }
        coach.finish={_,_ in};coach.onMotion=nil
        if let item=best {
            stage="通过真实骨架试做"
            if autoAccept {adopt(item)}
            else {stage="已通过试做，等待采纳";event(stage,item.problem.title+" · "+Self.percent(item.after.score))}
        }else if baseline?.valid==true {
            stage="保留现有动作";event(stage,"新方案没有带来足够的改善")
        }else{
            stage="仍需练习";event(stage,"候选没有通过检查，不保存为新技能")
        }
        autoAccept=true;completed?(best);update()
    }
    static func percent(_ value:Double)->String {String(format:"%.1f%%",value*100)}
    static func reason(_ grade:SkillGrade)->String {
        if !grade.valid {return String(grade.detail.components(separatedBy:"。").last(where:{!$0.isEmpty})?.prefix(42) ?? "未通过动作检查")}
        return "通过 · "+String(grade.detail.components(separatedBy:"。").first?.prefix(44) ?? "动作稳定")
    }
}
