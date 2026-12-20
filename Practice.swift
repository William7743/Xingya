import Foundation

/// Numerical motor programs are the sole extensibility surface here. Neither
/// saved memory nor a generated proposal can contain a tool call or source file.
struct PracticeProblem:Codable,Equatable {
    let id:String,script:String
    static let place=["head":"头顶","forehead":"额头","chin":"下巴","nose":"鼻尖","chest":"胸口","belly":"腹部","lshoulder":"左肩","rshoulder":"右肩","lelbow":"左肘","relbow":"右肘","lhand":"左手","rhand":"右手","lhip":"左髋","rhip":"右髋"]
    static let descriptors=["greet":"挥手问候","focus":"侧头聆听","palms":"双掌合拢","stretch":"伸展双臂","rest":"放松双手","balance":"重心转移"]
    var title:String {
        if let name=Self.descriptors[id]{return name}
        return (id.first=="r" ? "右手碰":"左手碰")+(Self.place[String(id.dropFirst(3))] ?? "目标")
    }
    var simple:Bool {
        guard let s=Score(script) else{return false}
        if id=="palms" {return s.tracks.count==2 && s.tracks.allSatisfy{$0.t==0 && $0.n==0 && $0.a>0.93}}
        return s.tracks.count==1 && s.tracks[0].key==id && s.tracks[0].a>=0.94 && s.tracks[0].t==0 && s.tracks[0].n==0
    }
    init(_ id:String,_ script:String){self.id=id;self.script=script}
    static func describe(_ script:String)->PracticeProblem? {
        guard let s=Score(script),s.duration<=6,s.tracks.count<=20 else{return nil}
        let keys=Set(s.tracks.map{$0.key})
        let goals=keys.intersection(Score.goalKeys).filter{!$0.hasSuffix("space")}
        if goals==Set(["rtolhand","ltorhand"]) {return PracticeProblem("palms",script)}
        if goals.count==1,let first=goals.first,place[String(first.dropFirst(3))] != nil,
           !["ltolhand","rtorhand","ltolelbow","rtorelbow"].contains(first),
           s.tracks.contains(where:{$0.key==first && $0.a>=0.85 && $0.n==0}){
            return PracticeProblem(first,script)
        }
        return nil
    }
    static func exercise(_ name:String)->PracticeProblem {
        let options=[
            "greet":"left 0 3 0.85 0;lwave 0.3 2.4 0.72 3",
            "stretch":"lspread 0 2.5 0.95 0;rspread 0 2.5 0.95 0",
            "focus":"yaw 0 2.4 0.39 0;tilt 0 2.4 0.22 0;eyes 0.7 0.34 0.91 0",
            "palms":"rtolhand 0 3 1 0;ltorhand 0 3 1 0",
            "rest":"left 0 2 0.75 0;right 0 2 0.75 0","balance":"lean 0 2.5 0.52 0;left 0.3 1.8 0.45 0"
        ]
        return PracticeProblem(name,"@motion "+(options[name] ?? (name+" 0 2.6 1 0")))
    }
    var isRecognized:Bool {Self.descriptors[id] != nil || (Score.goalKeys.contains(id) && Self.place[String(id.dropFirst(3))] != nil)}
    func accepts(_ program:String)->Bool {
        guard isRecognized,program.utf8.count<=1300,!program.contains("\n"),let s=Score(program),
              s.duration<=6,s.duration>=0.45,s.tracks.count<=20,s.tracks.allSatisfy({SkillTrial.supports($0.key) && $0.n<=4 && $0.d>=0.20}) else{return false}
        let points=Set(s.tracks.filter{Score.goalKeys.contains($0.key) && !$0.key.hasSuffix("space")}.map{$0.key})
        if id=="palms" {return points==Set(["ltorhand","rtolhand"])}
        if Self.descriptors[id] != nil {return points.isEmpty}
        return points==Set([id]) && s.tracks.contains(where:{$0.key==id && $0.a>=0.85 && $0.d>=0.45})
    }
    // Geometric edits span a distribution of poses. They are never promoted
    // on the strength of the generator alone: test each on an isolated body.
    // These two offline-verified inverse kinematic paths are part of the
    // supplied rig. Removing personal motor memories must not remove them.
    static let overhead: [String:VerifiedSkill] = {
        let file=resourceURL.deletingLastPathComponent().appendingPathComponent("Learning/crown-v1.json")
        var result=[String:VerifiedSkill]()
        for item in MotorMemo.read(file).skills where ["ltohead","rtohead"].contains(item.problem.id) {
            result[item.problem.id]=item
        }
        return result
    }()
    func alternatives()->[String] {
        let side=String(id.prefix(1)),part=String(id.dropFirst(3))
        var out=[String]()
        if let path=Self.overhead[id] { out.append(path.program) }
        if ["forehead","chin","head","nose"].contains(part) {
            for curl in [0.78,0.98] {
                out.append("@motion \(id) 0 3 1 0;\(side)index 0 3 -1 0;\(side)thumb 0 3 0.8 0;\(side)middle 0 3 \(curl) 0;\(side)ring 0 3 \(curl) 0;\(side)little 0 3 \(curl) 0")
            }
        }
        if Score.goalKeys.contains(id) {
            let sign=side=="r" ? 1.0:-1.0
            // Approach through a point in front of the shoulder, then retract
            // along the reverse arc. Sample a few signed lateral clearances.
            for (x,y,z) in [(0.45,0.0,0.25),(0.67,0.27,0.30),(0.27,-0.18,0.47)] {
                func via(_ start:String)->String{
                    let w=" "+start+" 1.5 "
                    var a=[side+"tospace"+w+"1 0",side+"offx"+w+String(sign*x)+" 0",side+"offz"+w+String(z)+" 0"]
                    if y != 0 {a.append(side+"offy"+w+String(y)+" 0")}
                    return a.joined(separator:";")
                }
                out.append("@motion "+via("0")+";"+id+" 1 3 1 0;"+via("3.5"))
            }
        }else if let s=Score(script){
            for factor:Float in [1.1,1.22,0.94] {
                out.append("@motion "+s.tracks.map{"\($0.key) \($0.t*factor) \($0.d*factor) \($0.a) \(Int($0.n))"}.joined(separator:";"))
            }
        }
        return out.filter(accepts)
    }
    func prompt(_ grade:SkillGrade)->String {
        let diagnostic=String(grade.detail.prefix(280))
        return """
        你是星芽的运动改进教练。根据一次实际离屏试做结果，为同一个动作编写一个可直接运行的更优候选。只返回一行 @motion 脚本，无代码块或解释。不得调用工具，不得执行电脑操作。
        目标编号 \(id)（\(title)），当前程序 \(script)
        实测 \(diagnostic)。得分 \(String(format:"%.3f",grade.score))，有效 \(grade.valid)。
        总长0.6到6秒，最多20个轨道，每条至少0.2秒。只改上身。保持目标接触轨道，接触幅度1、周期0、持续至少1秒。不要改变目标、用坐标偏移欺骗判定或进行走跳、剑术、转身。触摸脸部请伸出食指（index -1），其余手指自然握拢，指形覆盖整个触碰。若起落时手臂穿过躯干，建议在身前用同一侧的 space + offx/offz 先引导后退回，各约1.5秒，和接触段重叠约0.5秒，接触中途不可保留偏移。角色右手向内是X正，左手反向，Z正向前。旋转与过渡不要过快。
        """
    }
}
struct VerifiedSkill:Codable {
    let problem:PracticeProblem,program:String,source:String
    let before:SkillGrade,after:SkillGrade
    var acceptable:Bool {
        problem.accepts(program) && problem.accepts(problem.script) && after.valid && after.frames>=20 &&
        after.score.isFinite && before.score.isFinite && (0...1).contains(before.score) && (0...1).contains(after.score) &&
        after.score>max(0.62,before.score+0.008)
    }
}
struct MotorMemo:Codable {
    var schema=1
    var skills=[VerifiedSkill]()
    var habits=[String:Preference]()
    var explicitPreferences:[Float]?
    // Bounded numeric summaries of trial progress. The nullable extension
    // allows loading all prior versions of schema 1.
    var learningHistory:Data?
    var motionPatterns:Data?
    var greetingPreference:Data?
    var assistedDay=0,lastAttempt:TimeInterval=0
    struct Preference:Codable {
        var exposures=0,value:Float=0
        mutating func train(_ reward:Float){
            // Incremental value learning. Corrective feedback has a large
            // effect at first, then decays, with a floor for changing tastes.
            let alpha=max(0.105,min(0.48,1/sqrt(Float(exposures+3))))
            value=limit(value+alpha*(limit(reward,-1,1)-value),-1,1)
            exposures=min(5000,exposures+1)
        }
    }
    mutating func rate(_ key:String,_ reward:Float){
        var p=habits[key] ?? Preference()
        p.train(reward);habits[key]=p
    }
    func latest(_ id:String)->VerifiedSkill?{skills.last(where:{$0.problem.id==id && $0.acceptable})}
    static func read(_ url:URL)->MotorMemo{
        guard let data=try? Data(contentsOf:url),data.count<1_200_000,
              var memo=try? JSONDecoder().decode(Self.self,from:data),memo.schema==1 else{return MotorMemo()}
        memo.skills=Array(memo.skills.filter{$0.acceptable}.suffix(36))
        memo.habits=memo.habits.filter{$0.key.count<22 && $0.value.value.isFinite && $0.value.exposures>=0 && $0.value.exposures<=5000}
        return memo
    }
    @discardableResult func save(_ url:URL)->Bool {
        do{
            let folder=url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let encoded=try JSONEncoder().encode(self)
            try encoded.write(to:url,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
            return true
        }catch{return false}
    }
}
