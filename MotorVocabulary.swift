import Foundation

/// A deliberately finite set of labels for the prediction experiment.
/// Only a user command whose compiled movement matches a complete example
/// can produce an observation. Unrelated commands break the active episode.
struct MotorVocabulary {
    struct Label {
        let zh:String,en:String,program:String
        func text(_ english:Bool)->String {english ? en:zh}
    }
    // Stable numeric order, never reuse an existing index for a new meaning.
    static let choices:[(String,String)]=[
        ("点头","nod"),("微笑","smile"),("眨眼","blink"),("歪头","tilt my head"),("鞠躬","bow"),
        ("挥左手","wave my left hand"),("挥右手","wave my right hand"),("挥双手","wave both hands"),
        ("举左手","raise my left hand"),("举右手","raise my right hand"),("举双手","raise both hands"),
        ("左手握拳","make a fist with my left hand"),("右手握拳","make a fist with my right hand"),
        ("左手比耶","make a peace sign with my left hand"),("右手比耶","make a peace sign with my right hand"),
        ("左手竖拇指","give a left thumbs-up"),("右手竖拇指","give a right thumbs-up"),
        ("展开翅膀","spread my wings"),("收拢翅膀","fold my wings"),("振翅两次","flap my wings twice"),
        ("向左看","look left"),("向右看","look right"),("下蹲","squat"),("跳一下","jump"),
        ("双手合十","bring my palms together"),("左手碰额头","touch my forehead with my left hand"),
        ("右手碰额头","touch my forehead with my right hand"),("左手碰右肩","touch my right shoulder with my left hand"),
        ("右手碰左肩","touch my left shoulder with my right hand"),("左臂侧平举","extend my left arm to the side"),
        ("右臂侧平举","extend my right arm to the side"),("双臂侧平举","spread my arms")
    ]
    private static let labels:[Int:Label]={
        var result=[Int:Label](),seen=Set<String>()
        for (id,pair) in choices.enumerated() {
            guard MotionAssociations.isValid(id),let cmd=Cue(pair.0),!cmd.stop,Score(cmd.code) != nil,seen.insert(cmd.code).inserted else{continue}
            result[id]=Label(zh:pair.0,en:pair.1,program:cmd.code)
        }
        return result
    }()
    static func label(_ code:Int)->Label?{labels[code]}
    private static let byCode:[String:Int]=Dictionary(uniqueKeysWithValues:labels.map{($0.value.program,$0.key)})
    static func id(_ program:String)->Int?{byCode[program]}
    static func warm(){_=byCode.count}
}
