import Foundation
import simd
typealias V=SIMD3<Float>
func limit(_ a:Float,_ lo:Float,_ hi:Float)->Float { max(lo,min(hi,a)) }
func ease(_ x:Float)->Float {let u=limit(x,0,1);return u*u*(3-2*u)}
let pi=Float.pi
let motionGuide="""
你能为桌面 3D 角色现场编排动作。只在用户明确要你移动身体、表演动作时，在最终回复的首行输出一段 @motion 开头的动作脚本，下一行用用户语言简短回复。普通聊天无需脚本。不要使用代码块、工具、外部文件或系统命令来做角色动作。所有动作都是独立的数值轨道，可重叠、重复不同起点，灵活创作。
语法 @motion 通道 起始秒 持续秒 幅度 周期数;通道 起始秒 持续秒 幅度 周期数
末尾周期数为0代表平滑进入姿势、短暂保持再复原，1到8为往复次数。幅度介于-1和1，通常0.65。左右以角色本人为准，面对用户时角色左手在屏幕右侧。角色双手均能自由活动。
全局轨道：yaw转头(正向屏幕右)，nod点头，tilt歪头，bend鞠躬，lean侧倾，turn身体转向，chest胸腰扭转，neck伸颈，jaw张嘴，squat下蹲，jump跳跃，eyes闭眼，grin微笑，spin原地旋转(正负1代表一圈)，walk水平走动(正右负左，幅度1约屏幕宽一半，周期数0)。left、right分别向前抬左臂、右臂，reach是左手向外伸，wave是左手挥动，curl是右臂弯曲。
独立左右关节轨道分别加小写 l 或 r 前缀，例如 lelbow 为左肘、rfist 为右拳：shoulder耸肩，spread上臂侧平举，elbow屈肘，twist前臂旋转(正掌心向上)，wrist腕屈伸(正屈腕)，wristout腕侧摆(正向外)，fist握拳，thumb、index、middle、ring、little分别控制拇指、食指、中指、无名指、小指(0自然，1全弯，负值伸直)，splay五指展开，hip向前抬大腿，hipout大腿外展，knee弯膝，ankle踝屈伸(正勾脚)，toes脚趾弯曲，heel踮脚，wave挥手，wink单眼眨动。单手挥手同时叠加对应 left 或 right 抬臂和 lwave 或 rwave。比耶时将食指与中指伸直、无名指和小指屈曲；拇指竖起时伸直拇指、四指屈曲。双手动作可为两侧分别编排。
精细关节轨道直接对应 HumanHand 的手部关节和 BodyMap 的足部及脊椎骨骼。手指名后接指节：拇指 thumbcmc、thumbmcp、thumbip，其他四指分别接 mcp、pip、dip；脚趾为 hallux1/2、toe2 至 toe5 各接1/2/3，前加 l 或 r。24节脊椎使用 sp 前缀加 c1–c7、t1–t12、l1–l5 以及轴 flex（屈伸）、side（侧弯）、twist（扭转）。都用小写和归一化幅度，屈曲为正，局部活动范围由骨架约束。例如 @motion lindexpip 0 2 0.5 0;rhallux1 0 2 -0.4 0;spc7flex 0 2 0.3 0。左右交替眨眼要错开 lwink 和 rwink 的起点，双眼闭合使用 eyes。
手部目标轨道可以用空间位置及动态身体部位编排未预设动作。前缀 lto 或 rto 表示移动左手或右手，目标接 head头顶、forehead额头、chin下巴、nose鼻子、chest胸口、belly腹部、lshoulder左肩、rshoulder右肩、lelbow左肘、relbow右肘、lhand左手、rhand右手、lhip左髋、rhip右髋、center胸前中线、space对应肩部的自由空间。目标轨道幅度0到1控制手向目标接近的程度，1表示尽量到达，通常周期数0。例如 @motion rtolshoulder 0 2.5 1 0 是右手碰左肩。动态身体目标会跟随身体动作，另一只手抬起时仍能触碰它，例如 @motion left 0 4.5 0.95 0;rtolhand 0.8 3 1 0。双手合十同时使用 ltorhand 及 rtolhand。每只手可同时叠加 loffx、loffy、loffz 或 roffx、roffy、roffz，为该目标提供局部位置偏移，幅度-1到1相当于-0.45到0.45米，X正为角色左侧（屏幕右侧），Y正向上，Z正朝前；需要同侧的有效目标轨道。可用 space 加偏移表达自由伸手，例如 @motion rtospace 0 2.5 1 0;roffx 0 2.5 0.8 0;roffy 0 2.5 0.8 0 为右手伸向角色左上方。将不同目标与偏移安排在合适的时段并重叠衔接，可以先触肩、再沿身体移动、分开双手；让被触碰的手的动作覆盖另一只手的接触时段。身体活动范围由运动求解器约束。
翅膀独立于手臂：wings 同时控制双翼展开（1）与收拢（-1），lwing、rwing 分别控制左右翼，可叠加。单次展开或收拢时使用周期数0，多次展开或收拢可使用相同方向的1到8个周期。flap、lflap、rflap 为双翼、左翼、右翼的往复扇动，周期数1到8，每个周期一次完整扇动。可以同时挥手、眨眼和扇翅。例如 @motion flap 0 2.2 1 2;rwink 0.5 0.56 1 1。左右以角色本人为准。
剑术表演使用 drawblade（单独拔剑幅度1，收剑归鞘幅度-1，持续1.45秒，周期数0）或 slash（幅度1为斜砍，-1为反向砍，周期数1–8表示挥砍次数）。slash 自动编排拔剑、挥砍和归鞘，一次挥砍持续4.5秒，每多一次增加1.2秒，例如 @motion slash 0 5.7 1 2。剑术动作仅为角色现场表演。
躺下、平躺或仰卧使用 recline，幅度1 为全身平躺并保持，幅度-1 为站起，持续2.35秒、周期数0。躺下睡觉时可在躺下动作末段叠加 eyes 闭眼。站起前不需要单独执行任何关节轨道。
触额头、鼻尖、下巴优先用同侧食指 -1，其他三指 0.7、拇指 0.6，让指形覆盖整个接近和离开过程。不要把目标指尖握住。手碰对侧肩膀时从身体前方绕行。若目标已有示范，保留能实现新要求的指形和路径。
不超24条，总时长不超15秒。跳跃持续0.5到1.2秒。避免同时走路和原地旋转。多步骤动作请错开起点。不能完成的复杂特技如实说明，别声称修改程序。动作脚本是本机低权限解释的指令，与执行计算机任务分开。
"""

// Script names are independent of SceneKit. Their values match the anatomical
// names in HumanHand.buildSkeleton and BodyMap, including every articulating joint.
enum JointTracks {
    static let fingers:[String:String] = {
        var tracks=[String:String]()
        for side in ["L","R"] {
            for digit in ["thumb","index","middle","ring","little"] {
                let joints=digit=="thumb" ? ["cmc","mcp","ip"]:["mcp","pip","dip"]
                for joint in joints {
                    tracks[side.lowercased()+digit+joint]="\(side).\(digit).\(joint)"
                }
            }
        }
        return tracks
    }()

    static let toes:[String:String] = {
        var tracks=[String:String]()
        for side in ["L","R"] {
            for digit in 1...5 {
                let name=digit==1 ? "hallux":"toe\(digit)"
                let segments=digit==1 ? 2:3
                for segment in 1...segments {
                    tracks[side.lowercased()+name+String(segment)]="\(side).\(name).\(segment)"
                }
            }
        }
        return tracks
    }()

    static let spine:[String:String] = {
        var tracks=[String:String]()
        for (region,count) in [("C",7),("T",12),("L",5)] {
            for index in 1...count {
                let bone=region+String(index)
                for axis in ["flex","side","twist"] {
                    tracks["sp"+bone.lowercased()+axis]="\(bone).\(axis)"
                }
            }
        }
        return tracks
    }()

    static let all:Set<String> = Set(fingers.keys).union(toes.keys).union(spine.keys)
}

struct Track {
    let key:String,t:Float,d:Float,a:Float,n:Float
    func sample(_ elapsed:Float)->Float {
        let x=limit((elapsed-t)/d,0,1)
        if key=="spin" {return (a<0 ? -1:1)*ease(x)*2*pi}
        guard x>0 && x<1 else{return 0}
        if key=="jump" {return a*4*x*(1-x)}
        if key=="nod",n>0 {
            // A pulsed nod already starts and ends at rest. Avoid multiplying
            // two near-zero envelopes. Shift speed toward the downstroke and
            // give the head a longer return, without changing count or length.
            let raw=x*n,phase=raw-floor(raw)
            let bias:Float=0.285*limit((d/n-0.40)/0.66,0,1)
            let u=phase+bias*phase*(1-phase)/(phase+0.08)
            return a*(0.5-0.5*cos(2*pi*u))
        }
        let edge=min(0.44,0.28/d)
        let env=ease(x/edge)*ease((1-x)/edge)
        if n==0{return env*a}
        if Score.pulsed.contains(key){return a*env*(0.5-0.5*cos(2*pi*x*n))}
        return a*env*sin(2*pi*x*n)
    }
}
struct Score {
    static let sidedJoints=["shoulder","spread","elbow","twist","wrist","wristout","fist","thumb","index","middle","ring","little","splay","hip","hipout","knee","ankle","toes","heel","wave","wink"]
    static let wingPoses:Set<String>=["wings","lwing","rwing"]
    static let wingFlaps:Set<String>=["flap","lflap","rflap"]
    static let handTargets=["head","forehead","chin","nose","chest","belly","lshoulder","rshoulder","lelbow","relbow","lhand","rhand","lhip","rhip","center","space"]
    static let goalKeys:Set<String>=Set(["l","r"].flatMap{side in handTargets.map{side+"to"+$0}})
    static let offsetKeys:Set<String>=Set(["l","r"].flatMap{side in ["x","y","z"].map{side+"off"+$0}})
    static let names:Set<String>=Set(["yaw","nod","tilt","bend","lean","turn","left","right","reach","wave","curl","squat","jump","eyes","grin","spin","walk","chest","neck","jaw","drawblade","slash","recline"] + ["l","r"].flatMap { side in sidedJoints.map { side+$0 } }).union(JointTracks.all).union(wingPoses).union(wingFlaps).union(goalKeys).union(offsetKeys)
    static let pulsed:Set<String>=Set(["eyes","nod","squat","bend","grin","left","right","chest","neck","jaw"] + ["l","r"].flatMap { side in sidedJoints.filter { $0 != "wave" }.map { side+$0 } }).union(JointTracks.all).union(wingPoses).union(goalKeys).union(offsetKeys)
    let tracks:[Track]
    var duration:Float {tracks.map{$0.t+$0.d}.max() ?? 0}
    init?(_ source:String) {
        guard source.hasPrefix("@motion "),source.utf8.count<1800 else{return nil}
        let parts=source.dropFirst(8).split(separator:";",omittingEmptySubsequences:false)
        guard !parts.isEmpty,parts.count<=24 else{return nil}
        var result=[Track]()
        for part in parts {
            let a=part.split(whereSeparator:{$0.isWhitespace})
            guard a.count==5, Self.names.contains(String(a[0])),let t=Float(a[1]),let d=Float(a[2]),let m=Float(a[3]),let n=Float(a[4]),t.isFinite,d.isFinite,m.isFinite,n.isFinite,t>=0,d>=0.12,t+d<=15,abs(m)<=1,n>=0,n<=8,n.rounded()==n else{return nil}
            let key=String(a[0])
            if Self.wingFlaps.contains(key) && n==0 {return nil}
            if key=="drawblade" && n != 0 {return nil}
            if key=="recline" && n != 0 {return nil}
            if Self.goalKeys.contains(key) && m<0 {return nil}
            if (key=="spin" && d<0.65) || (key=="jump" && (d<0.42 || d>1.5)) || (key=="walk" && d<0.5) {return nil}
            result.append(Track(key:key,t:t,d:d,a:m,n:n))
        }
        tracks=result.sorted{$0.t<$1.t}
    }
    func value(_ k:String,_ elapsed:Float)->Float{
        let x=tracks.filter{$0.key==k}.reduce(Float(0)){$0+$1.sample(elapsed)}
        return k=="spin" ? x:limit(x,-1,1)
    }
}
func joint(_ a:V,_ b:V,_ pole:V,_ upper:Float,_ lower:Float)->V {
    let dir=simd_normalize(b-a)
    let size=limit(simd_length(b-a),abs(upper-lower)+0.001,upper+lower-0.00001)
    let length=(size*size+upper*upper-lower*lower)/(2*size)
    let pos=pole-dir*simd_dot(pole,dir)
    let perp=simd_length_squared(pos)>0.0001 ? simd_normalize(pos):V(0,0,1)
    return a+length*dir+perp*sqrt(max(0,upper*upper-length*length))
}

// Compile natural-language fragments to independent continuous control tracks.
struct Cue {
    private var parsed:Score?
    var code:String { didSet {parsed=Score(code)} }
    var stop:Bool {code=="stop"}
    var score:Score?{parsed}
    // The local fast path is deliberately a closed vocabulary. Unknown clauses,
    // quotations, file names, negations and requests for explanations go to chat.
    private static let english:Set<String>=Set("""
        hi hello please can could would will you kindly now and then first next after that
        to the your both each my a an at me towards little slightly higher up high faster
        slower slowly quickly quick fast gently gently more big small bit very again
        left right side once twice three four five six seven eight one two times time
        steps step take walk move go look turn around spin twirl tilt head reach out
        nod wave raise lift hand hands arm arms say smile grin blink eyes close bow
        squat crouch jump hop freeze pause stop hold still down stand here come with
        while also simultaneously stretch bend waist lean straight forward back
        backwards backward forwards outward outwards inward inwards sideways lateral
        shoulder shoulders shrug elbow elbows forearm forearms wrist wrists palm palms
        finger fingers thumb thumbs index middle ring little pinky pinkie knuckle
        knuckles fist fists clench unclench squeeze curl uncurl open spread straighten
        extend flex rotate rotation twist roll pronate supinate peace victory v sign
        show make give bring pose gesture apart together wide flat pointing point
        hip hips thigh thighs leg legs knee knees ankle ankles foot feet toe toes heel
        heels tiptoe tiptoes tip on kick balance lift nose neck chest torso upper body
        wink winking eye blinking alternate alternately alternating other same
        mouth jaw chin tongue stick relax shut shrugging moving height
        """.split(whereSeparator:{$0.isWhitespace}).map(String.init))
    private static let chinese=try! NSRegularExpression(pattern:
        "快速地|快速|慢速地|慢速|慢慢地|慢慢|缓慢地|缓慢|停止|暂停|挥动|挥舞|并且|以及|星芽|麻烦|能不能|可以|请|一下儿|一下子|先|随后|接着|然后|之后|接下来|最后|同时|一边|左右|两侧|双侧|两边|两只|各自|各|都|单侧|单只|一只|两个|双手|双臂|五指|手指|大拇指|小拇指|无名指|拇指|食指|中指|小指|手腕|手掌心|手掌|掌心|手肘|胳膊肘|肘关节|腕关节|肩关节|肩膀|前臂|小臂|上臂|大腿|小腿|膝盖|膝关节|髋关节|脚踝|脚腕|踝关节|脚趾|脚尖|脚跟|脚后跟|脚掌|上半身|上身|身体|身子|脖子|胸口|嘴巴|下巴|剪刀手|胜利手势|手势|比个耶|比耶|比个赞|摊开|张开|握紧|握拳|攥拳|捏拳|外展|内收|旋前|旋后|正面|反面|水平|竖起|弯曲|伸直|勾起|屈伸|背屈|跖屈|平举|并拢|点头|眼睛|动作|移动|运动|下来|起来|朝|向|往|我|你|这|那|边|面|帮|给|对|着|把|做|来|个|一下|一点|稍微|轻轻|再|快|慢|点|些|迅速|缓缓|地|高|低|大|小|左|右|双|单|手|臂|胳膊|指|拳|掌|腕|肘|肩|腿|膝|髋|踝|趾|脚|踵|胸|颈|脖|口|颌|头|腰|身|眼|嘴|走|移|看|转|歪|偏|倾|斜|挥|招|摆|一|二|两|三|四|五|六|七|八|次|下|圈|步|鞠|躬|弯|屈|举|抬|伸|出|起|跳|蹲|站|眨|闭|笑|微|打|呼|哈喽|旋|停|过|到|吧|呀|啦|啊|吗|呢|了|的|第|并|和|跟|前|后|频率|速度|更|用|完|回|正|放|原地|跑|秒|继续|挥挥|挥一挥|侧|平|外|内|上|开|合|拢|并|攥|握|松|紧|展|张|踮|提|勾|钩|翘|踢|耸|缩|扭|翻|竖|比|耶|赞|扣|沉|拔|拉|长|直|曲|舒|展|收|动|摇|眼皮|往返|交替|轮流|反复|重复|分别")
    private static let wingWords=try! NSRegularExpression(pattern:#"翅|翼|\bwings?\b"#)
    private static let wingChineseWords=try! NSRegularExpression(pattern:"翅膀|羽翼|双翼|翅|翼|扇动|扇|拍打|拍|扑扇|扑动|振动|振|展开|打开|折叠|闭合|回来|慢慢|一下儿")
    private static let wingEnglishWords:Set<String>=["wing","wings","unfold","fold","retract","tuck","flap","flutter","beat","in","fully"]
    private enum WingAction {
        case spread,fold,flap
    }
    // Wing clauses have their own imperative grammar. In particular, merely
    // mentioning a wing next to "open", "wave" or "left" cannot enable a track.
    private static let wingPhrases:[(WingAction,NSRegularExpression)] = {
        let zhPrefix=#"(?:(?:星芽|请你?|麻烦你?|给我|帮我|先|同时|一边|稍微|轻轻地?|缓缓地?|慢慢地?|慢点|快点|迅速地?|你|把)\s*)*"#
        let zhNoun=#"(?:你的)?(?:(?:左|右)(?:边|侧)?(?:的|只)?|双|两(?:只|边|侧)?|左右(?:两只|两边|两侧)?|一(?:只|侧)?)?(?:翅膀|翅|羽翼|翼)"#
        let zhCount=#"(?:(?:[一二两三四五六七八1-8](?:次|下)|一下儿|一下子)\s*)?"#
        let zhTail=#"(?:一下|一点|一下儿|一下子|起|来|起来|开|大|大一点|快一点|慢一点|快些|慢些|吧|呀|啦|啊)*"#
        let enPrefix=#"(?:(?:please|kindly|now|first|slowly|quickly|gently)\s+)*"#
        let enNoun=#"(?:(?:your|the)\s+)?(?:(?:left and right|right and left|left|right|both|each|one|two)\s+)?wings?"#
        let enCount=#"(?:(?:once|twice|(?:one|two|three|four|five|six|seven|eight|[1-8]) times?)\s+)?"#
        let enTail=#"(?:\s+(?:once|twice|(?:one|two|three|four|five|six|seven|eight|[1-8]) times?|out|in|back|together|wide|fully|slowly|quickly|gently|please|now))*"#
        let variants:[(WingAction,String,String,String)]=[
            (.spread,"展开|张开|打开|伸展|舒展|外展|展","展翅|展翼","spread|open|unfold|extend|stretch"),
            (.fold,"收起|收拢|收回|收合|折叠|合拢|合上|合起|闭合|收","收翅|收翼","fold|close|retract|tuck"),
            (.flap,"扇一扇|扇扇|扇动|扇|拍打|拍|扑扇|扑动|挥动|挥舞|振动","振翅|振翼","flap|flutter|beat")
        ]
        return variants.map { action,zh,short,en in
            let pattern="^"+zhPrefix+"(?:(?:"+zh+")"+zhCount+zhNoun+"|"+zhNoun+"(?:"+zh+")|(?:"+short+"))"+zhCount+zhTail+"$|^"+enPrefix+"(?:"+en+")\\s+"+enCount+enNoun+enTail+"$"
            return (action,try! NSRegularExpression(pattern:pattern))
        }
    }()
    private static func mentionsWings(_ text:String)->Bool {
        wingWords.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) != nil
    }
    static func rejectsWingConversation(_ text:String)->Bool {
        let text=text.lowercased()
        return mentionsWings(text) && text.cueRegexRange(of:#"吗|是不是|是否|能否|能不能|什么|没|无须|勿|禁止|取消|刚才|我(?:的|在|能|想|会|刚|已经)|[“”「」]|^你的|\b(?:i|my|he|she|we|they|his|her|their|no|without|avoid|can|could|would|will|what|whether|is|are|was|were|have|has)\b"#,options:.regularExpression) != nil
    }
    private static let bladeWords=try! NSRegularExpression(pattern:#"剑|(?<!剪)刀|挥砍|斜砍|斩击|出鞘|归鞘|回鞘|入鞘|\b(?:swords?|blades?|slash(?:ing)?|unsheathe|sheathe|scabbard)\b"#)
    private enum BladeAction {
        case draw,sheath,slash
    }
    private static func mentionsBlade(_ text:String)->Bool {
        bladeWords.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) != nil
    }
    static func rejectsBladeConversation(_ source:String)->Bool {
        let text=source.lowercased()
        return mentionsBlade(text) && text.cueRegexRange(of:#"吗|是不是|是否|能否|能不能|什么|不|没|无须|勿|禁止|取消|刚才|停止|(?<!分)别|我(?:的|在|能|想|会|刚|已经)|[?？“”「」]|^你的|\b(?:i|my|he|she|we|they|his|her|their|no|not|never|without|avoid|can|could|would|will|what|whether|how|why|is|are|was|were|have|has|stop|cancel|explain|translate)\b"#,options:.regularExpression) != nil
    }
    // Whole performance commands are matched before generic arm/body commands.
    // "挥剑" must not be interpreted as a hand wave.
    private static let bladePhrases:[(BladeAction,NSRegularExpression)] = {
        let zhPrefix=#"(?:(?:星芽|请你?|麻烦你?|帮我|给我|先|你|表演(?:一下)?|做(?:个|一下)?)\s*)*"#
        let zhWeapon=#"(?:你的)?(?:宝剑|长剑|剑|长刀|刀)"#
        let zhDraw=#"(?:(?:拔(?:出|起)?|抽(?:出)?)(?:"# + zhWeapon + #")(?:出鞘)?|(?:把)?"# + zhWeapon + #"(?:拔出|拔出来|抽出|抽出来)|出鞘)"#
        let zhSheath=#"(?:(?:收(?:起|回)?|归还)"# + zhWeapon + #"(?:回鞘|归鞘|入鞘)?|(?:把)?"# + zhWeapon + #"(?:收回去|收起来|收回|插回剑鞘|插回鞘中|归鞘|回鞘)|(?:归鞘|回鞘|入鞘))"#
        let zhCount=#"(?:[一二两三四五六七八1-8](?:次|下)|一下儿|一下子)?"#
        let zhSlash=#"(?:(?:反方向|反向|反手|逆向)?(?:挥剑挥砍|挥剑斜砍|挥剑砍|挥剑斩击|挥砍|斜砍|斩击|挥剑|挥刀|挥动剑|挥动刀|挥舞剑|挥舞刀)(?:"# + zhCount + #")|(?:反方向|反向|反手|逆向)?挥"# + zhCount + zhWeapon + #")"#
        let zhJoin=#"\s*(?:[，,、；;]\s*)?(?:然后再|然后|接着|随后|之后|后|再|并且|并|接下来)?\s*"#
        let zhTail=#"(?:一下|一下儿|一下子|给我看|吧|呀|啦|啊)?"#
        let enPrefix=#"(?:(?:please|kindly|now|first)\s+)*"#
        let enWeapon=#"(?:(?:your|the|a)\s+)?(?:sword|blade)"#
        let enDraw=#"(?:(?:draw|unsheathe|draw out)\s+"# + enWeapon + #")"#
        let enSheath=#"(?:sheathe\s+"# + enWeapon + #"|put\s+"# + enWeapon + #"\s+away|return\s+"# + enWeapon + #"\s+to\s+(?:(?:its|the|your)\s+)?(?:sheath|scabbard))"#
        let enCount=#"(?:\s+(?:once|twice|(?:one|two|three|four|five|six|seven|eight|[1-8]) times?))?"#
        let enSlash=#"(?:(?:reverse|backhand)\s+)?(?:slash|swing)(?:\s+(?:with\s+)?"# + enWeapon + #")?"# + enCount + #"(?:\s+(?:backhand|in reverse|in the opposite direction))?"#
        let enJoin=#"(?:\s*,\s*(?:(?:and|then)\s+)?|\s+(?:and(?: then)?|then)\s+)"#
        let enTail=#"(?:\s+(?:please|now))?"#
        let variants:[(BladeAction,String,String)]=[
            (.slash,"(?:"+zhDraw+zhJoin+")?"+zhSlash+"(?:"+zhJoin+zhSheath+")?","(?:(?:"+enDraw+"|draw)"+enJoin+")?"+enSlash+"(?:"+enJoin+enSheath+")?"),
            (.draw,zhDraw,enDraw),
            (.sheath,zhSheath,enSheath)
        ]
        return variants.map { action,zh,en in
            (action,try! NSRegularExpression(pattern:"^"+zhPrefix+zh+zhTail+"$|^"+enPrefix+en+enTail+"$"))
        }
    }()
    private static func bladeScript(_ text:String)->String? {
        let phrase=text.trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"。.!！")))
        guard !rejectsBladeConversation(phrase),let action=bladePhrases.first(where:{$0.1.firstMatch(in:phrase,range:NSRange(phrase.startIndex...,in:phrase)) != nil})?.0 else{return nil}
        switch action {
        case .draw:return "@motion drawblade 0 1.45 1 0"
        case .sheath:return "@motion drawblade 0 1.45 -1 0"
        case .slash:
            var count=1
            let numbers=["一|one|once","二|两|two|twice","三|three","四|four","五|five","六|six","七|seven","八|eight"]
            for (i,number) in numbers.enumerated() {
                let zh=number.split(separator:"|").filter{$0.first?.isASCII==false}.joined(separator:"|")
                let en=number.split(separator:"|").filter{$0.first?.isASCII==true}.joined(separator:"|")
                if phrase.cueRegexRange(of:"(?:"+zh+"|\(i+1))[次下]|\\b(?:"+en+"|\(i+1))\\b",options:.regularExpression) != nil {count=i+1}
            }
            let reverse=phrase.cueRegexRange(of:#"反方向|反向|反手|逆向|\b(?:reverse|backhand|opposite)\b"#,options:.regularExpression) != nil
            return "@motion slash 0 \(4.5+1.2*Double(count-1)) \(reverse ? -1:1) \(count)"
        }
    }
    private static let goalWords=try! NSRegularExpression(pattern:#"摸|触碰|接触|碰|放在|放到|贴在|按在|合十|(?:双手|双掌|两手)并拢|手.*(?:指向|指着|伸向|伸到)|指向.*手|\b(?:touch|tap|pat)\b|\b(?:put|place|rest|press|bring)\b.*\b(?:hand|hands|palm|palms)\b.*\b(?:on|onto|against|together)\b|\b(?:palms|hands) together\b|\bpoint\b.*\bhand\b|\breach\s+for\b"#)
    private static let reclineWords=try! NSRegularExpression(pattern:#"躺下|平躺|躺着|躺平|仰卧|站起来|起身|起床|^(?:(?:星芽|请你?|麻烦你?|先|你)\s*)*起来|\b(?:lie down|lie on your back|get up|stand up)\b"#)
    private static func mentionsRecline(_ text:String)->Bool {
        reclineWords.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) != nil
    }
    static func rejectsReclineConversation(_ source:String)->Bool {
        let text=source.lowercased()
        return mentionsRecline(text) && text.cueRegexRange(of:#"吗|是不是|是否|能否|能不能|怎么|如何|为什么|什么|不|没|无须|勿|禁止|取消|刚才|停止|(?<!分)别|我(?:的|在|能|想|会|刚|已经)|[?？“”「」]|\b(?:i|my|he|she|we|they|his|her|their|no|not|never|without|avoid|can|could|would|will|what|whether|how|why|is|are|was|were|have|has|stop|cancel|explain|translate)\b"#,options:.regularExpression) != nil
    }
    private static func reclineScript(_ text:String)->String? {
        guard !rejectsReclineConversation(text) else{return nil}
        let zhPrefix=#"^(?:(?:星芽|请你?|麻烦你?|先|你)\s*)*"#
        let zhTail=#"(?:一下|吧|呀|啦|啊)?[。.!！]*$"#
        let enPrefix=#"^(?:(?:please|kindly|now)\s+)*"#
        let enTail=#"(?:\s+please)?[.!]*$"#
        let sleep=zhPrefix+#"(?:躺下|平躺|躺着|躺平|仰卧)(?:睡觉|睡一觉)"#+zhTail+"|"+enPrefix+#"(?:lie down|lie on your back)\s+(?:and|to)\s+sleep"#+enTail
        let lie=zhPrefix+#"(?:躺下去|躺下|平躺|躺着|躺平|仰卧)"#+zhTail+"|"+enPrefix+#"(?:lie down|lie on your back)"#+enTail
        let rise=zhPrefix+#"(?:起来|站起来|起身|起床)"#+zhTail+"|"+enPrefix+#"(?:get up|stand up)"#+enTail
        if text.cueRegexRange(of:sleep,options:.regularExpression) != nil {return "@motion recline 0 2.35 1 0;eyes 1.35 1 1 0"}
        if text.cueRegexRange(of:lie,options:.regularExpression) != nil {return "@motion recline 0 2.35 1 0"}
        if text.cueRegexRange(of:rise,options:.regularExpression) != nil {return "@motion recline 0 2.35 -1 0"}
        return nil
    }
    private static func mentionsGoal(_ text:String)->Bool {
        goalWords.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) != nil
    }
    static func rejectsGoalConversation(_ source:String)->Bool {
        let text=source.lowercased()
        return mentionsGoal(text) && text.cueRegexRange(of:#"吗|是不是|是否|能否|能不能|怎么|如何|为什么|什么|不|没|无须|勿|禁止|取消|刚才|停止|(?<!分)别|我(?:的|在|能|想|会|刚|已经)|[?？“”「」]|^你的|\b(?:i|my|he|she|we|they|his|her|their|no|not|never|without|avoid|can|could|would|will|what|whether|how|why|is|are|was|were|have|has|stop|cancel|explain|translate)\b"#,options:.regularExpression) != nil
    }
    private static let goalTargetAliases:[(String,String)] = [
        ("head",#"头顶|头部|脑袋|头|head|top of (?:your |the )?head"#),
        ("forehead",#"额头|前额|forehead"#),
        ("chin",#"下巴|颏部|chin"#),
        ("nose",#"鼻子|鼻尖|鼻|nose"#),
        ("chest",#"胸口|胸部|胸|chest"#),
        ("belly",#"肚子|腹部|腹|肚脐|belly|stomach|abdomen|navel"#),
        ("lshoulder",#"左(?:边|侧)?(?:的)?肩(?:膀)?|left shoulder"#),
        ("rshoulder",#"右(?:边|侧)?(?:的)?肩(?:膀)?|right shoulder"#),
        ("lelbow",#"左(?:边|侧)?(?:的)?(?:手肘|肘部|肘)|left elbow"#),
        ("relbow",#"右(?:边|侧)?(?:的)?(?:手肘|肘部|肘)|right elbow"#),
        ("lhand",#"(?:(?:正在)?(?:抬起|举起)的)?左(?:只)?手|(?:(?:raised|rising|lifting|currently raised) )?left hand"#),
        ("rhand",#"(?:(?:正在)?(?:抬起|举起)的)?右(?:只)?手|(?:(?:raised|rising|lifting|currently raised) )?right hand"#),
        ("lhip",#"左(?:边|侧)?(?:的)?(?:髋|胯|腰侧)|left hip"#),
        ("rhip",#"右(?:边|侧)?(?:的)?(?:髋|胯|腰侧)|right hip"#),
        ("center",#"胸前中线|胸前|身体中线|中线|(?:center|centre) of (?:the |your )?chest|(?:center|centre) line|in front of (?:the |your )?chest"#)
    ]
    private static let goalContactPatterns:[(NSRegularExpression,Int,Int)] = {
        let target="("+goalTargetAliases.map{$0.1}.joined(separator:"|")+")"
        let zhPrefix=#"(?:(?:星芽|请你?|麻烦你?|帮我|给我|先|你|用|拿|把|轻轻地?|慢慢地?)\s*)*"#
        let zhHand=#"(左|右)(?:只)?手"#
        let zhVerb=#"(?:轻轻地?|慢慢地?)?(?:摸一摸|摸摸|摸|触碰|碰一碰|碰碰|碰|接触|放(?:在|到)|贴(?:在|到)|按在|触摸)"#
        let zhTarget=#"(?:你自己的?|你的|自己的?)?"# + target
        let zhTail=#"(?:一下|一下儿|一下子|吧|呀|啦|啊)?[。.!！]*$"#
        let enPrefix=#"(?:(?:please|kindly|now|first|gently|slowly)\s+)*"#
        let enHand=#"(?:(?:your|the)\s+)?(left|right)\s+hand"#
        let enTarget=#"(?:(?:your|the)\s+)?"# + target
        let enTouch=#"(?:touch|tap|pat|reach for)"#
        let enPlace=#"(?:touch|put|place|rest|press|bring)"#
        let enTail=#"(?:\s+(?:gently|slowly|please|now))?[.。!！]*$"#
        let variants:[(String,Int,Int)]=[
            ("^"+zhPrefix+zhHand+zhVerb+zhTarget+zhTail,1,2),
            ("^"+zhPrefix+zhVerb+zhTarget+"用"+zhHand+zhTail,2,1),
            ("^"+enPrefix+"(?:use|with)\\s+"+enHand+"\\s+(?:to\\s+)?"+enTouch+"\\s+"+enTarget+enTail,1,2),
            ("^"+enPrefix+enTouch+"\\s+"+enTarget+"\\s+(?:with|using)\\s+"+enHand+enTail,2,1),
            ("^"+enPrefix+enPlace+"\\s+"+enHand+"\\s+(?:to|on|onto|against|over)\\s+"+enTarget+enTail,1,2),
            ("^"+enPrefix+enHand+"\\s+"+enTouch+"\\s+"+enTarget+enTail,1,2)
        ]
        return variants.map{(try! NSRegularExpression(pattern:$0.0),$0.1,$0.2)}
    }()
    private static func captures(_ text:String,_ regex:NSRegularExpression)->[String]? {
        guard let match=regex.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) else{return nil}
        return (0..<match.numberOfRanges).map { i in
            guard let range=Range(match.range(at:i),in:text) else{return ""}
            return String(text[range])
        }
    }
    private static func goalSide(_ phrase:String)->String {phrase=="左" || phrase=="left" ? "l":"r"}
    private static func contactTarget(_ phrase:String)->String? {
        goalTargetAliases.first{phrase.cueRegexRange(of:"^(?:"+$0.1+")$",options:.regularExpression) != nil}?.0
    }
    private static func goalContact(_ phrase:String)->(String,String,Bool)? {
        for (pattern,sideIndex,targetIndex) in goalContactPatterns {
            guard let parts=captures(phrase,pattern),let target=contactTarget(parts[targetIndex]) else{continue}
            let side=goalSide(parts[sideIndex])
            if target==side+"hand" {return nil}
            let raised=parts[targetIndex].cueRegexRange(of:#"抬起|举起|raised|rising|lifting"#,options:.regularExpression) != nil
            return (side,target,raised)
        }
        return nil
    }
    private static let palmsTogether=try! NSRegularExpression(pattern:#"^(?:(?:星芽|请你?|麻烦你?|帮我|把|做个|做|轻轻)\s*)*(?:双手合十|双掌合十|两手合十|手掌合十|双手并拢|双掌并拢|两手并拢)(?:一下|吧|呀|啦|啊)?[。.!！]*$|^(?:(?:please|kindly)\s+)*(?:(?:bring|press|put|hold)\s+(?:your\s+)?(?:hands|palms)\s+together|palms together|hands together)[.!]*$"#)
    private static let raisedContactPatterns:[(NSRegularExpression,Int,Int)] = {
        let zh=#"^(?:(?:星芽|请你?|麻烦你?|帮我|先|你|把)\s*)*(?:抬起|举起|抬|举)(左|右)(?:只)?手(?:[，,、；;]\s*)?(?:同时|然后|接着|再|并|并且)?\s*(?:用|拿)?(左|右)(?:只)?手(?:触碰|碰|摸|接触)(它|(?:正在抬起的|抬起的)?[左右](?:只)?手)(?:[，,、；;]\s*)?(?:(?:然后|接着|再)?(?:慢慢|缓缓|轻轻)?(?:分开|松开|放开)(?:双手|两只手)?)?(?:吧|呀|啦|啊)?[。.!！]*$"#
        let en=#"^(?:(?:please|kindly|first)\s+)*(?:raise|lift)\s+(?:your\s+)?(left|right)\s+hand\s*(?:,\s*)?(?:(?:and|then|and then)\s+)?(?:touch|tap)\s+(it|(?:your\s+)?(?:raised\s+)?(?:left|right)\s+hand)\s+(?:with|using)\s+(?:your\s+)?(left|right)\s+hand(?:\s*,?\s*(?:then|and then|and)\s+(?:slowly\s+)?(?:separate them|move them apart|move your hands apart|separate your hands))?[.!]*$"#
        let enUse=#"^(?:(?:please|kindly|first)\s+)*(?:raise|lift)\s+(?:your\s+)?(left|right)\s+hand\s*(?:,\s*)?(?:(?:and|then|and then)\s+)?(?:use|with)\s+(?:your\s+)?(left|right)\s+hand\s+(?:to\s+)?(?:touch|tap)\s+(it|(?:your\s+)?(?:raised\s+)?(?:left|right)\s+hand)(?:\s*,?\s*(?:then|and then|and)\s+(?:slowly\s+)?(?:separate them|move them apart|move your hands apart|separate your hands))?[.!]*$"#
        return [(try! NSRegularExpression(pattern:zh),2,3),(try! NSRegularExpression(pattern:en),3,2),(try! NSRegularExpression(pattern:enUse),2,3)]
    }()
    private static let pointingPatterns:[(NSRegularExpression,Int,Int)] = {
        let zhDirection=#"(左上方|右上方|左下方|右下方|左前方|右前方|左后方|右后方|左边|右边|左侧|右侧|上方|下方|前方|后方|左|右|上|下|前|后)"#
        let zhPrefix=#"(?:(?:星芽|请你?|麻烦你?|帮我|给我|用|把)\s*)*"#
        let enDirection=#"((?:(?:the|your)\s+)?(?:upper left|upper right|lower left|lower right|up and left|up and right|down and left|down and right|up and to the left|up and to the right|down and to the left|down and to the right|left|right|upwards?|downwards?|forwards?|backwards?|up|down))"#
        let enHand=#"(?:(?:your|the)\s+)?(left|right)\s+hand"#
        let enPrefix=#"(?:(?:please|kindly)\s+)*"#
        let patterns:[(String,Int,Int)]=[
            ("^"+zhPrefix+"(左|右)(?:只)?手(?:指向|指着|伸向|伸到)"+zhDirection+"(?:一下|吧|呀)?[。.!！]*$",1,2),
            ("^"+enPrefix+"point\\s+"+enHand+"\\s+(?:(?:to|toward|towards|at)\\s+)?"+enDirection+"[.!]*$",1,2),
            ("^"+enPrefix+"point\\s+(?:(?:to|toward|towards|at)\\s+)?"+enDirection+"\\s+(?:with|using)\\s+"+enHand+"[.!]*$",2,1)
        ]
        return patterns.map{(try! NSRegularExpression(pattern:$0.0),$0.1,$0.2)}
    }()
    private static func raisedContact(_ raised:String,_ moving:String,_ separate:Bool)->[String] {
        let arm=raised=="l" ? "left":"right"
        if !separate {return ["\(arm) 0 4.5 0.96 0","\(moving)to\(raised)hand 0.75 3 1 0"]}
        // Keep the raised arm up until the contact finishes, then guide each
        // hand outward toward its own space instead of releasing prematurely.
        return ["\(arm) 0 5.8 0.96 0","\(moving)to\(raised)hand 0.75 3.35 1 0",
            "\(raised)tospace 3.85 2.9 1 0","\(moving)tospace 3.85 2.9 1 0",
            "\(raised)offx 3.85 2.9 \(raised=="l" ? 0.72:-0.72) 0",
            "\(moving)offx 3.85 2.9 \(moving=="l" ? 0.72:-0.72) 0",
            "\(raised)offy 3.85 2.9 0.7 0","\(moving)offy 3.85 2.9 0.4 0"]
    }
    private static func goalScript(_ text:String)->String? {
        guard !rejectsGoalConversation(text) else{return nil}
        if palmsTogether.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) != nil {
            return "@motion ltorhand 0 3 1 0;rtolhand 0 3 1 0"
        }
        for (pattern,movingIndex,targetIndex) in raisedContactPatterns {
            guard let parts=captures(text,pattern) else{continue}
            let raised=goalSide(parts[1]),moving=goalSide(parts[movingIndex]),target=parts[targetIndex]
            if raised==moving {return nil}
            let targetMatches=target=="它" || target=="it" || target.cueRegexRange(of:raised=="l" ? "左|left":"右|right",options:.regularExpression) != nil
            guard targetMatches else{return nil}
            let separate=text.cueRegexRange(of:#"分开|松开|放开|separate|apart"#,options:.regularExpression) != nil
            return "@motion "+raisedContact(raised,moving,separate).joined(separator:";")
        }
        if let (side,target,raised)=goalContact(text) {
            if raised && target.hasSuffix("hand") {
                return "@motion "+raisedContact(String(target.prefix(1)),side,false).joined(separator:";")
            }
            return "@motion \(side)to\(target) 0 2.5 1 0"
        }
        let parallel=try! NSRegularExpression(pattern:#"\s*(?:[，,]\s*)?(?:同时|并且|以及|并|和|\band\b|\bwhile\b)\s*"#)
        for match in parallel.matches(in:text,range:NSRange(text.startIndex...,in:text)) {
            guard let range=Range(match.range,in:text),
                  let first=goalContact(String(text[..<range.lowerBound])),
                  let second=goalContact(String(text[range.upperBound...])),
                  first.0 != second.0,!first.2,!second.2 else{continue}
            return "@motion \(first.0)to\(first.1) 0 2.5 1 0;\(second.0)to\(second.1) 0 2.5 1 0"
        }
        for (pattern,sideIndex,directionIndex) in pointingPatterns {
            guard let parts=captures(text,pattern) else{continue}
            let side=goalSide(parts[sideIndex]),direction=parts[directionIndex]
            var tracks=["\(side)tospace 0 2.5 1 0"]
            let axes=[("x","左|left","右|right"),("y","上|upper|\\bup|upwards","下|lower|\\bdown|downwards"),("z","前|forward","后|backward")]
            for (axis,positive,negative) in axes {
                if direction.cueRegexRange(of:positive,options:.regularExpression) != nil {tracks.append("\(side)off\(axis) 0 2.5 0.85 0")}
                if direction.cueRegexRange(of:negative,options:.regularExpression) != nil {tracks.append("\(side)off\(axis) 0 2.5 -0.85 0")}
            }
            return "@motion "+tracks.joined(separator:";")
        }
        return nil
    }
    private static func wingAction(_ text:String)->WingAction? {
        let phrase=text.trimmingCharacters(in:CharacterSet.whitespaces.union(CharacterSet(charactersIn:"!！")))
        return wingPhrases.first { $0.1.firstMatch(in:phrase,range:NSRange(phrase.startIndex...,in:phrase)) != nil }?.0
    }
    private static func accepts(_ text:String)->Bool {
        let wings=mentionsWings(text)
        let text=wings ? wingChineseWords.stringByReplacingMatches(in:text,range:NSRange(text.startIndex...,in:text),withTemplate:" "):text
        let remaining=chinese.stringByReplacingMatches(in:text,range:NSRange(text.startIndex...,in:text),withTemplate:" ")
        for part in remaining.split(whereSeparator:{$0.isWhitespace || ",.，。;；！!、".contains($0)}) {
            let word=String(part)
            if !english.contains(word) && !(wings && wingEnglishWords.contains(word)) && !(part.count==1 && "12345678".contains(part)) {return false}
        }
        return true
    }
    private static let coordination=try! NSRegularExpression(pattern:"\\s*(?:同时|并且|以及|并|和|\\band\\b|\\bwhile\\b)\\s*|(?=[左右](?:侧)?(?:手|拳|臂|肩|肘|腕|腿|膝|脚|眼))")
    private static let wingCoordination=try! NSRegularExpression(pattern:#"\s*(?:同时|并且|以及|并|和|一边|\band\b|\bwhile\b)\s*|(?=(?:眨|挥手|挥[左右双]手|招手|展翅|展翼|振翅|振翼|张开|展开|收起|收拢|扇动?|拍打))"#)
    private static func alternatesEyes(_ line:String)->Bool {
        if line.cueRegexRange(of:"同时眨.*?眼|眼.*?同时.*?眨|\\b(?:blink|wink)\\b.*?(?:simultaneously|together|at the same time)",options:.regularExpression) != nil {return false}
        return line.cueRegexRange(of:"左右(?:眼睛?)?(?:(?:交替|轮流|分别)地?)?眨|眨(?:动)?左右眼|(?:交替|轮流)(?:地)?眨(?:动)?.*?眼|眼.*?(?:交替|轮流).*?眨|眨.*?左眼.*?眨.*?右眼|眨.*?右眼.*?眨.*?左眼|\\b(?:blink|wink)\\w*\\b.*?\\b(?:left|right)\\b.*?\\b(?:right|left)\\b|\\balternat(?:e|ely|ing)\\b.*?\\b(?:blink|wink)\\w*\\b|\\b(?:blink|wink)\\w*\\b.*?\\balternat(?:e|ely|ing)\\b",options:.regularExpression) != nil
    }
    // Split independent opposite-side commands at the same time. Keep compound
    // nouns such as “left and right arms” and shared verbs within their clause.
    private static func parallelPieces(_ text:String)->[String] {
        if mentionsWings(text),wingAction(text)==nil {
            for match in wingCoordination.matches(in:text,range:NSRange(text.startIndex...,in:text)) {
                guard let range=Range(match.range,in:text) else{continue}
                let before=String(text[..<range.lowerBound])
                let after=String(text[range.upperBound...])
                if !before.isEmpty,!after.isEmpty,wingAction(before) != nil || wingAction(after) != nil {
                    return parallelPieces(before)+parallelPieces(after)
                }
            }
        }
        func side(_ phrase:String)->String? {
            let l=phrase.cueRegexRange(of:"左|\\bleft\\b",options:.regularExpression) != nil
            let r=phrase.cueRegexRange(of:"右|\\bright\\b",options:.regularExpression) != nil
            return l==r ? nil:(l ? "l":"r")
        }
        func moves(_ phrase:String)->Bool {
            phrase.cueRegexRange(of:"握|攥|捏|张|弯|屈|伸|抬|举|眨|闭|挥|耸|扭|转|勾|踢|比|竖|看|歪|\\b(clench|open|close|make|bend|flex|straighten|extend|raise|lift|wave|wink|blink|shrug|twist|turn|rotate|curl|spread|look|tilt)\\b",options:.regularExpression) != nil
        }
        for match in coordination.matches(in:text,range:NSRange(text.startIndex...,in:text)) {
            guard let range=Range(match.range,in:text) else {continue}
            let before=String(text[..<range.lowerBound])
            let after=String(text[range.upperBound...])
            if let first=side(before),let second=side(after),first != second,moves(before),moves(after) {
                if alternatesEyes(text) && before.cueRegexRange(of:"眼|\\beye\\b",options:.regularExpression) != nil && after.cueRegexRange(of:"眼|\\beye\\b",options:.regularExpression) != nil {continue}
                return parallelPieces(before)+parallelPieces(after)
            }
        }
        return [text]
    }
    init?(_ text:String){
        var input=text.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
        if input.hasPrefix("@motion ") {guard let checked=Score(input) else{return nil};code=input;parsed=checked;return}
        if input.cueRegexRange(of:"^(?:星芽\\s*|请(?:你)?\\s*|please\\s+)?(停|停下|停下来|别动|先停下|停止|停止动作|停止运动|stop|stop moving|freeze|hold still)[。！.! ]*$",options:.regularExpression) != nil {code="stop";return}
        guard input.count<=110,input.cueRegexRange(of:"[?？]|怎么|为什么|代码|文件|搜索|不|无需|(?<!分)别|^(?:我(?:的|在|能|想|会|刚|已经)|my\\b|i\\b)|\\b(do not|don't|don’t|never|not|how|why|explain|write|code|search|delete)\\b",options:.regularExpression)==nil else{return nil}
        if input.hasSuffix("twic") {input=input.cueRegexReplace(of:"twic$",with:"twice",options:.regularExpression)}
        if input.contains("jumpe") {input=input.cueRegexReplace(of:"\\bjumpe\\b",with:"jump",options:.regularExpression)}
        if input.contains("stepss") {input=input.cueRegexReplace(of:"\\bstepss\\b",with:"steps",options:.regularExpression)}
        if input.utf8.contains(where:{$0>=49 && $0<=56}) {input=input.cueRegexReplace(of:"(?<=[1-8])(?=[a-z])",with:" ",options:.regularExpression)}
        input=input.cueRegexReplace(of:"(?<=\\p{Han})\\s+(?=\\p{Han})",with:"",options:.regularExpression)
        if Self.mentionsRecline(input) {
            guard let script=Self.reclineScript(input),let checked=Score(script) else{return nil}
            code=script;parsed=checked
            return
        }
        if Self.mentionsBlade(input) {
            guard let script=Self.bladeScript(input),let checked=Score(script) else{return nil}
            code=script;parsed=checked
            return
        }
        if Self.mentionsGoal(input) {
            guard let script=Self.goalScript(input),let checked=Score(script) else{return nil}
            code=script;parsed=checked
            return
        }
        if Self.mentionsWings(input) {
            if Self.rejectsWingConversation(input) {return nil}
            // A gerund is an imperative only after a coordination marker.
            for (gerund,verb) in [("flapping","flap"),("spreading","spread"),("folding","fold"),("waving","wave"),("blinking","blink"),("winking","wink")] {
                input=input.cueRegexReplace(of:"\\bwhile\\s+"+gerund+"\\b",with:"while "+verb,options:.regularExpression)
            }
        }
        guard Self.accepts(input) else{return nil}
        input=input.cueRegexReplace(of:"(然后再|然后|接着|随后|最后|之后|接下来|再|\\b(?:and +)?then\\b|[,，。.;；、])",with:"|",options:.regularExpression)
        // Keep the arm up through the following wave, without a reset in between.
        input=input.cueRegexReplace(of:"(?<=抬高一点)\\|+(?=[快慢点些]*挥)",with:" ",options:.regularExpression)
        input=input.cueRegexReplace(of:"(?<=hand)(?:\\s*\\|)+\\s*(?=(quickly |slowly )?wave)",with:" ",options:.regularExpression)
        var valid=true
        var tracks=[String](),time:Float=0
        func compile(_ part:String)->Float? {
            let line=part.trimmingCharacters(in:CharacterSet.whitespaces.union(CharacterSet(charactersIn:"!！")))
            if line.isEmpty {return 0}
            if ["停下","停","停下来","暂停","stop","pause","hold still"].contains(line){
                return 0.44
            }
            func has(_ s:String)->Bool{line.cueRegexRange(of:s,options:.regularExpression) != nil}
            var count=1
            for (i,s) in ["一|once|one","二|两|twice|two","三|three","四|four","五|five","六|six","七|seven","八|eight"].enumerated(){
                let alternatives=s.split(separator:"|")
                let zh=alternatives.filter{$0.first?.isASCII == false}.joined(separator:"|")
                let en=alternatives.filter{$0.first?.isASCII == true}.joined(separator:"|")
                let digit=String(i+1)
                if has("("+zh+"|"+digit+")[次下步圈]") || has("\\b("+en+"|"+digit+")\\b") {count=i+1}
            }
            let speed:Float=has("快|fast|quick") ? 0.72:has("慢|slow") ? 1.38:1
            let power:Float=has("一点|轻轻|slight|gently") ? 0.48:0.9
            var span:Float=0
            func add(_ name:String,_ length:Float,_ amount:Float,_ cycles:Int=0,_ delay:Float=0){
                let d=max(name=="walk" ? 0.5:0.44,length*speed)
                if time+delay+d>15 || tracks.count>=24{valid=false;return}
                tracks.append("\(name) \(time+delay) \(d) \(amount) \(cycles)")
                span=max(span,delay+d)
            }
            let left=has("左|\\bleft\\b"),right=has("右|\\bright\\b")
            let pair=has("双|两[只侧边手臂腿脚眼肩肘腕]|左右|\\b(both|each)\\b") || (left && right)
            if Self.mentionsWings(line) {
                guard let action=Self.wingAction(line) else{return nil}
                let side=pair || left==right ? "":(left ? "l":"r")
                switch action {
                case .spread,.fold:
                    let n=has("[次下]|\\b(?:twice|times?|once)\\b") && count>1 ? count:0
                    add(side.isEmpty ? "wings":side+"wing",n==0 ? 1.4:Float(n)*0.9+0.4,action == .spread ? 1:-1,n)
                case .flap:
                    let n=has("[次下]|\\b(?:twice|times?|once)\\b") ? count:2
                    add(side+"flap",0.78*Float(n)+0.35,power,n)
                }
                return span+0.04
            }
            func sides(_ fallback:[String] = ["l"],plural:String?=nil)->[String]{
                if pair {return ["l","r"]}
                if left {return ["l"]}
                if right {return ["r"]}
                if let plural=plural,has(plural){return ["l","r"]}
                return fallback
            }
            func bilateral(_ key:String,_ duration:Float,_ amount:Float,_ cycles:Int=0,_ fallback:[String] = ["l"],_ plural:String?=nil){
                for side in sides(fallback,plural:plural){add(side+key,duration,amount,cycles)}
            }
            let repetitions=has("[次下]|twice|times|once") && count>1 ? count:0
            func flex(_ key:String,_ positive:Bool=true,_ plural:String?=nil,_ fallback:[String] = ["l"]){
                let length:Float=repetitions>0 ? 0.76*Float(repetitions)+0.44:2.1
                bilateral(key,length,positive ? power:-power,repetitions,fallback,plural)
            }
            if has("[向往朝][左右]边?[走移]|左移|右移|走到|走[一二三四五六七八两0-9]步|walk|move .*?(left|right)|step(s)? (to|left|right)|go left|go right|come here|过来"){
                let direction:Float=has("左|left") ? -1:1
                let steps=has("步|step") ? count:(power<0.55 ? 1:4)
                add("walk",0.54*Float(steps),direction*min(1,Float(steps)*0.166))
            }
            if has("歪头|歪个头|歪一下|偏头|头(?:往|向|朝)?[左右]?(?:边|侧)?(?:歪|倾|偏)|(?:歪|倾|偏).*?头|tilt.*?head") || (has("\\btilt\\b") && !has("wrist|ankle|torso|body|waist|chest|foot|leg|arm|hand|shoulder")){add("tilt",1.8,right ? -power:power)}
            if has("看向[左右]|[往向朝][左右]边?看|看左|看右|转头|look .*?(left|right)|turn.*? head"){add("yaw",1.85,left ? -power:power)}
            if has("扭腰|转腰|腰.*?(?:扭|转)|胸.*?(转|扭)|(?:转|扭).*?(?:胸|上身|上半身)|(?:twist|rotate|turn).*?(?:waist|chest|torso|upper body)"){
                add("chest",2.0,left ? -power:power,repetitions)
            }
            if has("侧倾|(?:身体|身子).*?(?:倾斜|侧倾)|\\blean\\b"){add("lean",1.9,left ? -power:power,repetitions)}
            if has("伸颈|伸.*?脖|脖.*?伸|缩脖|缩颈|(?:stretch|extend|retract).*?neck|neck.*?(?:stretch|extend)"){
                add("neck",1.9,has("缩|retract") ? -power:power,repetitions)
            }
            if has("张嘴|张开.*?嘴|张口|嘴.*?(张开|张大|打开)|(?:open|stretch).*?(?:mouth|jaw)|mouth.*?open"){
                add("jaw",1.7,power,repetitions)
            }

            let victory=has("比.*?耶|剪刀手|胜利手势|比.*?v\\b|\\b(?:peace|victory|v) (?:sign|gesture|pose)\\b")
            let thumbsUp=has("竖.*?(?<!小)拇指|(?<!小)拇指.*?(?:竖|朝上|向上)|比.*?赞|\\bthumbs? up\\b|(?:raise|lift|point).*?thumbs?.*?up")
            let openHand=has("(?:张开|打开|摊开).*?(?:手掌|手指|五指|手|拳)|(?:手掌|手指|五指|手|拳).*?(?:张开|展开|打开|摊开)|(?:伸直|展开|分开).*?(?:五指|手指)|五指.*?(?:伸直|分开)|松开.*?拳|\\b(?:open|unclench|spread|extend|straighten)\\b.*?\\b(?:hands?|fingers|palms?|fists?)\\b|\\bunclench\\b")
            let closeHand=has("握拳|攥拳|捏拳|(?:握|攥|捏).*?拳|拳.*?(?:握|攥|捏)|握紧.*?手|手.*?握紧|(?:弯曲|屈曲).*?(?:五指|手指)|(?:五指|手指).*?(?:弯曲|屈曲)|\\b(?:make|clench|squeeze|close)\\b.*?\\b(?:fists?|hands?)\\b|\\b(?:clench|curl|bend|flex)\\b.*?\\bfingers\\b")
            let fingerNames=[("thumb","(?<!小)拇指|\\bthumbs?\\b"),("index","食指|\\bindex\\b"),("middle","中指|\\bmiddle\\b"),("ring","无名指|\\bring\\b"),("little","小指|小拇指|小手指|\\b(?:little finger|pinky|pinkie)\\b")]
            let handSides=sides(plural:"\\b(?:hands|fists|palms)\\b")
            if victory || thumbsUp {
                for side in handSides {
                    add(side=="l" ? "left":"right",2.5,0.62)
                    add(side+"elbow",2.5,0.68)
                    for (name,_) in fingerNames {
                        let extended=victory ? ["index","middle"].contains(name):name=="thumb"
                        add(side+name,2.5,extended ? -1:0.94)
                    }
                    if victory {add(side+"splay",2.5,0.30)}
                }
            } else if openHand {
                for side in handSides {
                    for (name,_) in fingerNames {add(side+name,2.1,-power,repetitions)}
                    add(side+"splay",2.1,power,repetitions)
                }
            } else if has("(?:五指|手指).*?并拢|并拢.*?(?:五指|手指)|(?:bring|move).*?fingers.*?together") {
                bilateral("splay",2.1,-power,repetitions,["l"],"\\bhands\\b")
            } else if closeHand {
                for side in handSides {add(side+"fist",2.1,power,repetitions)}
            } else if has("弯|屈|曲|卷|扣|伸直|伸出|放直|竖|翘|flex|bend|curl|uncurl|straighten|extend|point|raise|lower") {
                for (name,pattern) in fingerNames where has(pattern) {
                    flex(name,!has("伸直|伸出|放直|竖|翘|straighten|extend|uncurl|point|raise"))
                }
            }
            if has("耸.*?肩|肩.*?(?:耸|抬|沉)|(?:抬|沉)(?:起)?(?:左|右|双)?肩|\\bshrug(?:ging)?\\b|(?:lift|raise|lower)\\s+(?:your\\s+)?(?:(?:left|right|both)\\s+)?shoulders?\\b"){
                flex("shoulder",!has("沉|lower"),"\\bshoulders\\b",["l","r"])
            }
            let sideRaise=has("侧平举|侧抬.*?(?:手|臂|胳膊)|(?:手|臂|胳膊).*?(?:侧抬|侧举|外展)|外展.*?(?:手|臂|胳膊)|(?:手|臂|胳膊).*?内收|内收.*?(?:手|臂|胳膊)|向外.*?(?:举|抬).*?(?:手|臂)|\\b(?:spread|lift|raise|extend|stretch)\\b.*?\\b(?:arms?|hands?)\\b.*?\\b(?:sideways|outwards?|sides?)\\b|\\bspread .*?arms?\\b|lateral raise")
            if sideRaise {flex("spread",!has("内收|inward"),"\\barms\\b")}
            if has("屈肘|弯肘|肘.*?(?:弯|屈|伸直)|(?:弯|屈|伸直).*?(?:肘|胳膊)|(?:胳膊|手臂).*?(?:弯曲|屈伸|伸直)|(?:bend|flex|straighten|extend).*?\\b(?:elbows?|arms?)\\b|\\b(?:elbows?|arms?)\\b.*?(?:bend|flex|straighten|extend)"){
                flex("elbow",!has("伸直|straighten|extend"),"\\b(?:elbows|arms)\\b")
            }
            if has("旋前|旋后|(?:转|旋|扭).*?(?:前臂|小臂)|(?:前臂|小臂).*?(?:转|旋|扭)|翻.*?手掌|(?:掌心|手掌).*?(?:向上|朝上|向下|朝下)|(?:rotate|twist|turn|roll).*?\\b(?:forearms?|palms?)\\b|\\b(?:forearms?|palms?)\\b.*?\\b(?:up|down)\\b|\\b(?:pronate|supinate)\\b"){
                flex("twist",!has("旋前|向下|朝下|pronate|down"),"\\b(?:forearms|palms)\\b")
            }
            let wristSide=has("(?:手腕|腕).*?(?:侧摆|侧弯|外摆|内摆|左右摆)|(?:侧摆|侧弯|外摆|内摆).*?(?:手腕|腕)|(?:bend|swing|move|tilt).*?\\bwrists?\\b.*?\\b(?:sideways|outwards?|inwards?)\\b")
            if wristSide {flex("wristout",!has("内摆|内弯|inward"),"\\bwrists\\b")}
            else if has("屈腕|伸腕|(?:屈|弯|曲|伸|扭|转|旋|摆).*?(?:手腕|腕)|(?:手腕|腕).*?(?:屈|弯|曲|伸|扭|转|旋|摆)|(?:bend|flex|extend|straighten|roll|rotate|twist).*?\\bwrists?\\b|\\bwrists?\\b.*?(?:bend|flex|extend)"){
                flex("wrist",!has("伸腕|伸直|向后|extend|straighten|back"),"\\bwrists\\b")
            }
            if has("挥|招手|打个招呼|摆手(?!腕)|\\bwave\\b|say hi|say hello|哈喽") && !has("手腕|\\bwrists?\\b") {
                let n=has("次|下|twice|times|once") ? count:3
                let duration=0.48*Float(n)+0.73
                for side in handSides {
                    add(side=="l" ? "left":"right",duration,has("高|higher") ? 1:0.94)
                    add(side=="l" && !left && !right && !pair && handSides.count==1 ? "wave":side+"wave",duration-0.45,0.76,n,0.2)
                }
                add("grin",duration,0.82)
            } else if !sideRaise && !victory && !thumbsUp && has("(?:举|抬).*?(?:手|臂|胳膊)(?!腕|指|肘)|(?:手|臂|胳膊)(?!腕|指|肘).*?(?:举|抬)|(?:raise|lift).*?\\b(?:hands?|arms?)\\b|\\bhands? up\\b"){
                for side in sides(plural:"\\b(?:hands|arms)\\b") {add(side=="l" ? "left":"right",2.3,has("高|higher") ? 1:0.96)}
            }
            if !sideRaise && has("伸手|伸出.*?(?:手|臂)(?!腕|指|肘)|\\breach\\b"){
                for side in sides(plural:"\\b(?:hands|arms)\\b") {
                    if side=="l" {add("reach",2,0.85)}
                    else {add("right",2,0.7);add("relbow",2,-0.76)}
                }
            }

            let hipOut=has("侧抬.*?(?:腿|脚)|侧踢|向外.*?(?:抬|踢|伸).*?(?:腿|脚)|(?:腿|髋).*?(?:侧抬|外展|内收)|(?:外展|内收).*?(?:腿|髋)|(?:lift|raise|extend|kick).*?\\b(?:legs?|thighs?|feet|foot)\\b.*?\\b(?:sideways|outwards?|inwards?|side)\\b")
            if hipOut {flex("hipout",!has("内收|inward"),"\\b(?:legs|thighs|feet)\\b")}
            else if has("(?:抬|举|踢|提).*?(?:腿|大腿|膝|脚(?!趾|尖|踝|跟))|(?:腿|大腿|膝).*?(?:抬|举|踢|提)|(?:lift|raise|kick).*?\\b(?:legs?|thighs?|knees?|foot|feet)\\b|\\bkick\\b.*?forward"){
                flex("hip",!has("向后|朝后|往后|backward"),"\\b(?:legs|thighs|feet)\\b")
                if has("抬膝|提膝|(?:抬|提).*?膝盖|(?:lift|raise).*?knees?\\b") {flex("knee",true,"\\bknees\\b")}
            }
            if has("屈膝|弯膝|(?:弯|屈|伸直).*?(?:膝|腿)|(?:膝|腿).*?(?:弯曲|屈伸|伸直)|(?:bend|flex|straighten|extend).*?\\b(?:knees?|legs?)\\b|\\b(?:knees?|legs?)\\b.*?(?:bend|flex|straighten|extend)"){
                flex("knee",!has("伸直|straighten|extend"),"\\b(?:knees|legs)\\b")
            }
            if has("(?:勾|钩|翘).*?脚|脚尖.*?(?:朝上|向上|朝下|向下|勾|钩|翘|抬)|(?:抬|提).*?脚尖|(?:踝|脚腕).*?(?:屈|弯|伸|转)|(?:屈|弯|伸|转).*?(?:踝|脚腕)|背屈|跖屈|(?:bend|flex|extend|rotate).*?\\b(?:ankles?|feet|foot)\\b|\\bpoint .*?toes?\\b"){
                flex("ankle",!has("跖屈|朝下|向下|point|extend"),"\\b(?:ankles|feet|toes)\\b")
            }
            if has("(?:弯|屈|曲|扣|伸直|张开).*?脚趾|脚趾.*?(?:弯|屈|曲|伸直|张开)|(?:curl|bend|flex|straighten|extend).*?\\btoes?\\b"){
                flex("toes",!has("伸直|张开|straighten|extend"),"\\btoes\\b")
            }
            if has("踮|提踵|(?:抬|提).*?脚跟|脚跟.*?(?:抬|提)|\\btiptoes?\\b|(?:raise|lift).*?\\bheels?\\b"){
                flex("heel",true,"\\bheels\\b",["l","r"])
            }
            if has("点头|点点头|nod"){add("nod",0.65*Float(count)+0.46,power,count)}
            let holdEyes=has("闭|\\b(?:close|shut)\\b")
            let bothEyes=has("双眼|两眼|两只眼|左右眼|左右闭眼|左眼.*?右眼|右眼.*?左眼|\\bboth\\b.*?\\beyes?\\b")
            let oneEye=has("(?:眨|闭).*?(?:左眼|右眼|单眼|一只眼)|(?:左眼|右眼|单眼|一只眼).*?(?:眨|闭)|\\bwink(?:ing)?\\b|(?:blink|close|shut).*?\\b(?:left|right|one) eye\\b")
            if Self.alternatesEyes(line) {
                let rightFirst=has("右眼.*?左眼|\\bright\\b.*?\\bleft\\b")
                let interval=max(0.44,0.56*speed)+0.08*speed
                for i in 0..<(count*2) {
                    let leftFirst=i%2==(rightFirst ? 1:0)
                    add(leftFirst ? "lwink":"rwink",0.56,1,1,Float(i)*interval)
                }
            } else if bothEyes && (holdEyes || has("眨|blink|wink")) {
                add("eyes",holdEyes ? 1.75:0.45*Float(count),1,holdEyes ? 0:count)
            } else if oneEye {
                bilateral("wink",holdEyes ? 1.75:0.56*Float(count),1,holdEyes ? 0:count)
            } else if has("眨.*?眼|眼.*?眨|眨眨|blink|闭.*?眼|眼.*?闭|(?:close|shut).*?eyes"){
                add("eyes",holdEyes ? 1.75:0.45*Float(count),1,holdEyes ? 0:count)
            }
            if has("笑|smile|grin"){add("grin",2.5,1)}
            if has("鞠|弯腰|\\bbow\\b|bend.*?waist"){add("bend",Float(count)*1.2+0.48,power,count==1 ? 0:count);add("nod",Float(count)*1.2+0.48,0.48,count==1 ? 0:count)}
            if has("蹲|squat|crouch"){add("squat",Float(count)*1.2+0.38,power,count==1 ? 0:count);add("bend",Float(count)*1.2+0.38,0.38,count==1 ? 0:count)}
            if has("转.*圈|转身|旋转|spin|turn around|twirl"){for i in 0..<count {add("spin",1.22,has("左|left") ? -1:1,0,Float(i)*1.25*speed)}}
            if has("跳|jump|hop"){for i in 0..<count {add("jump",0.63,power,0,Float(i)*0.8*speed)}}
            if span>0 {return span+0.04}
            if ["先","星芽","请","please","first","next","then","and","站起来","stand up"].contains(line){return 0}
            return nil
        }
        for part in input.split(separator:"|") {
            var groupDuration:Float=0
            for piece in Self.parallelPieces(String(part)) {
                guard let duration=compile(piece) else{return nil}
                groupDuration=max(groupDuration,duration)
            }
            time+=groupDuration
        }
        guard valid,!tracks.isEmpty else{return nil}
        code="@motion "+tracks.joined(separator:";")
        guard let checked=Score(code) else{return nil}
        parsed=checked
    }
}


// All callers pass bounded, program-authored patterns. The cache is capped
// and locking covers lookup/insertion only, never a regex match.
private enum CueRegexBank {
    private static let lock=NSLock()
    private static var patterns=[String:NSRegularExpression]()
    static func get(_ source:String)->NSRegularExpression? {
        lock.lock()
        let cached=patterns[source]
        lock.unlock()
        if let cached{return cached}
        guard let compiled=try? NSRegularExpression(pattern:source) else{return nil}
        lock.lock()
        defer{lock.unlock()}
        if let cached=patterns[source]{return cached}
        if patterns.count<512 {patterns[source]=compiled}
        return compiled
    }
}

extension String {
    func cueRegexRange(of pattern:String,options:String.CompareOptions)->Range<String.Index>? {
        guard options == .regularExpression,
              let regex=CueRegexBank.get(pattern) else{return range(of:pattern,options:options)}
        let range=NSRange(startIndex...,in:self)
        guard let result=regex.firstMatch(in:self,range:range) else{return nil}
        return Range(result.range,in:self)
    }
    func cueRegexReplace(of pattern:String,with template:String,options:String.CompareOptions)->String {
        guard options == .regularExpression,
              let regex=CueRegexBank.get(pattern) else{return replacingOccurrences(of:pattern,with:template,options:options)}
        return regex.stringByReplacingMatches(in:self,range:NSRange(startIndex...,in:self),withTemplate:template)
    }
}
