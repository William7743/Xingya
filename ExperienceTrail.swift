import Foundation

/// A small session-only episodic index. Contains only measured practice
/// outcomes. Never memorize transcripts, image data, formulas or names.
final class ExperienceTrail {
    enum Kind:String,CaseIterable {case reach,path,duet,star,inertia
        var starLike:Bool {self == .star || self == .inertia}
        func name(_ en:Bool)->String {
            switch self {
            case .reach:return en ? "reach practice":"伸手练习"
            case .path:return en ? "a new hand path":"现场编舞"
            case .duet:return en ? "a dance I composed":"自主编舞"
            case .star:return en ? "ordinary star wind":"普通星风"
            case .inertia:return en ? "inertial star wind":"惯性星风"
            }
        }
    }
    struct Entry {
        let kind:Kind
        let independent:Bool
        let success:Bool
        let count:Int
        let error:Double
        let changed:Bool
        let key:Int
        let duet:MeasuredDuet?
        let recorded=ProcessInfo.processInfo.systemUptime
        var age:Double {ProcessInfo.processInfo.systemUptime-recorded}
    }
    private(set) var list=[Entry]()
    var last:Entry? {list.last}
    func clear(_ categories:[Kind]=Kind.allCases){list.removeAll{categories.contains($0.kind)}}
    func record(_ kind:Kind,independent:Bool,success:Bool,count:Int,error:Double,changed:Bool=false,key:Int=0,duet:MeasuredDuet?=nil){
        guard (1...5000).contains(count),error.isFinite,error>=0,error<=2500 else{return}
        if list.count>=32 {list.removeFirst()}
        list.append(Entry(kind:kind,independent:independent,success:success,count:count,error:error,changed:changed,key:key,duet:kind == .duet && success ? duet:nil))
    }
    var bodyNote:String {
        guard let e=last else{return ""}
        let cost=e.kind.starLike ? "\(e.count)笔，星图距离\(String(format:"%.3f",e.error))" :
            "\(e.count)个指尖读数，均方根偏差\(String(format:"%.3f",e.error))毫米"
        let change=e.changed ? "复核后重学了星风。":""
        return "本次运行最近练习为"+e.kind.name(false)+"，"+(e.independent ? "自主发起":"用户发起")+"，"+(e.success ? "完成":"没完成")+"。"+cost+"。"+change
    }
    func recall(_ en:Bool,compare:Bool)->String? {
        guard let e=last else{return nil}
        let previous=list.dropLast().last{$0.kind==e.kind}
        let name=e.kind.name(en)
        if !e.success {
            return en ? "My last attempt at \(name) didn't finish. I won't count it as a success." :
                "上次的\(name)没做完。我会把它和成功的记录分开。"
        }
        if e.kind.starLike {
            var fact=en ? "In \(name) I reached the ring in \(e.count) strokes." : "\(name)这轮，我用了 \(e.count) 笔送达。"
            if e.changed {
                fact+=en ? "My prediction kept missing, so I checked it again and learned the new response." : "预测接连偏了，我复核后重新学了手势对星星的作用。"
            }else if compare,let p=previous,p.success {
                let delta=p.count-e.count
                if delta==0 {fact+=en ? "The previous goal took the same number of strokes.":"和上一个目标笔数相同。"}
                else {
                    let word=delta>0 ? (en ? "fewer":"少"):(en ? "more":"多")
                    fact+=en ? "That's \(abs(delta)) \(word) than before. The targets differed, so it's a rough comparison." :
                        "比上一轮\(word)用 \(abs(delta)) 笔。两个目标不同，只能粗略比较。"
                }
            }else{
                fact+=en ? String(format:"The final gap was %.3f map units.",e.error):String(format:"离环心还差 %.3f 个星图单位。",e.error)
            }
            return fact
        }
        let mm=String(format:"%.3f",e.error)
        var fact=en ? "I finished \(name). The RMS fingertip error in my virtual skeleton was \(mm) mm." :
            "刚才的\(name)做完了。虚拟骨架上，指尖的均方根偏差是 \(mm) 毫米。"
        if !compare,let details=e.duet {
            fact=details.detail(en)+(en ? " ":"")+fact
        }
        if compare,let p=previous,p.success {
            if let same=list.dropLast().last(where:{$0.success && $0.kind==e.kind && e.key != 0 && $0.key==e.key}) {
                let before=String(format:"%.3f",same.error)
                fact+=en ? "The previous measured run of this path was \(before) mm." :
                    "上一次做同一条路线是 \(before) 毫米。"
                // Only distinguish an error change visible at the displayed precision.
                if before==mm {
                    fact+=en ? " At this precision the two readings agree.":"按显示精度，两次相同。"
                }else if same.error>e.error {
                    fact+=en ? " This run was closer to the path.":"这次更贴近路线。"
                }else {
                    fact+=en ? " This run was a little further off.":"这次离路线远了一点。"
                }
            }else{
                fact+=en ? "The earlier path was different, so I can't say I've improved yet.":"前一次路线不同，还不能判断是不是进步了。"
            }
        }else if e.independent {
            fact+=en ? "I chose to try that one while it was quiet.":"这是我空闲时自己挑的练习。"
        }
        return fact
    }
}
