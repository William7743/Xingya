import Foundation

/// Ground a short local utterance in the same record that can be replayed.
/// The score measures one rehearsal. It is not a general intelligence score.
extension PracticeProblem {
    var spokenEnglish:String {
        let side=id.hasPrefix("r") ? "right":"left"
        let parts=["head":"the top of my head","forehead":"my forehead","chin":"my chin","nose":"my nose","chest":"my chest","belly":"my stomach","lshoulder":"my left shoulder","rshoulder":"my right shoulder","lelbow":"my left elbow","relbow":"my right elbow","lhand":"my left hand","rhand":"my right hand","lhip":"my left hip","rhip":"my right hip"]
        if let part=parts[String(id.dropFirst(3))] {return "touch "+part+" with my "+side+" hand"}
        return ["greet":"wave","focus":"tilt my head","palms":"bring my palms together","stretch":"stretch my arms","rest":"relax my hands","balance":"shift my weight"][id] ?? "try this movement"
    }
}
struct IntentLanguage {
    static func invitation(_ skill:VerifiedSkill,_ english:Bool,_ variety:Int=0)->String{
        let task=skill.problem
        let s=String(task.id.dropFirst(3))
        let point=["head","forehead","chin","nose"].contains(s)
        let hand=task.id.first=="r" ? "右":"左"
        let side=task.id.first=="r" ? "right":"left"
        if point && skill.program.contains("index"),let target=PracticeProblem.place[s] {
            if english {
                let destination=["head":"the top of my head","forehead":"my forehead","nose":"my nose","chin":"my chin"][s] ?? "the target"
                return "I’ve been practicing touching "+destination+" with my "+side+" index finger. Want to see?"
            }
            return "我想用"+hand+"手食指轻点"+target+"。帮我看看落点准不准？"
        }
        if skill.program.contains("space") && (s=="lshoulder" || s=="rshoulder") {
            let aim=s=="lshoulder" ? "左":"右"
            let direction=s=="lshoulder" ? "left":"right"
            if english {return "I found a smoother way to reach my "+direction+" shoulder. Want to see what my "+side+" arm does?"}
            return "我换了个角度碰"+aim+"肩。想看看"+hand+"臂是怎么绕过去的吗？"
        }
        if english {
            if variety%2==0 {return "I found a better way to "+task.spokenEnglish+". Want to see it?"}
            return "I’d like a second opinion. Can I show you how I "+task.spokenEnglish+"?"
        }
        if skill.program.contains("space"){return "我给"+task.title+"换了条路线。你想看看手臂怎么绕过去吗？"}
        return "我想试试"+task.title+"。你帮我看看自然吗？"
    }
    static func learned(_ skill:VerifiedSkill,_ english:Bool)->String{
        let a=MotorLearning.percent(skill.before.score),b=MotorLearning.percent(skill.after.score)
        if english {return "I practiced how to "+skill.problem.spokenEnglish+". The rehearsal score went from "+a+" to "+b+". Want to see it?"}
        return "我练了"+skill.problem.title+"，试做评分从"+a+"提高到"+b+"。想看看吗？"
    }
    /// Guidance phrases are consumed only after a matching action or question.
    static let yes:Set<String>=["好","行","可以","可以啊","好啊","好呀","好的","好吧","想","想看","看看","我看看","试试","给我看","给我看看","来吧","演示","演示一下","好你试试","yes","yes please","ok","okay","sure","let's see","show me","go ahead","please do"]
    static let no:Set<String>=["不要","算了","不用","不用了","不看","先不","不想","不想看","下次吧","稍后吧","no","not now","no thanks","maybe later"]
    static let quiet:Set<String>=["太频繁了","安静一会儿","别打扰我","太吵了","quiet please","please give me a minute","leave me alone"]
    static let more:Set<String>=["多跟我说话","可以主动说话","你可以主动找我聊天","主动点","talk to me more","you can speak up"]
    static let praise:Set<String>=["喜欢","真棒","很棒","不错","做得好","这次不错","很自然","我喜欢这个动作","good job","i like that","nice move","well done","that looks natural"]
    static let critique:Set<String>=["不喜欢","这次不行","不太自然","太僵了","有点生硬","不自然","不好看","too stiff","that looks awkward","i don't like that"]
}
