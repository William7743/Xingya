import Foundation
import NaturalLanguage

/// Additional rejection-only guard for explicitly requested motion guesses.
/// Never return an action, never override the existing semantic gate, and
/// never interpret a refusal as a command or a correction to a pending action.
enum ClarificationSafetyGate {
    private struct Rule {
        let reason: String
        let chinese: NSRegularExpression
        let english: NSRegularExpression
        init(_ reason: String, _ chinese: String, _ english: String) {
            self.reason = reason
            self.chinese = try! NSRegularExpression(pattern: chinese)
            self.english = try! NSRegularExpression(pattern: english)
        }
    }
    private static let rules: [Rule] = [
        Rule("omission",
             #"无意|免(?:了|做|去|掉)|省(?:去|掉|略)|略(?:去|过)|算了|罢了|删掉|略掉|跳过"#,
             #"\b(?:skip|omit|exclude|scrap|never\s+mind|forget\s+about|leave\b.*\bout|drop\b.*\bfrom)\b"#),
        Rule("correction",
             #"更正|纠正|说反|说错|改为|改成|改用|换为|换成|换用|重选|重新选择|换到另一(?:侧|边|只)"#,
             #"\b(?:correction|correct\s+(?:it|that|the)|scratch\s+that|replace\b.*\bwith|change\b.*\bto|swap\b.*\bfor|switch\b.*\bto|opposite\s+side)\b"#),
        Rule("ambiguousTarget",
             #"这(?:边|只|个).*(?:还是|或者|或)那(?:边|只|个)|那(?:边|只|个).*(?:还是|或者|或)这(?:边|只|个)|(?:一侧|一只|一边|一个).*(?:另一侧|另一只|另一边|另一个)|任选|随你|随便|替我挑|自己选|挑一侧"#,
             #"\b(?:this\b.*\bor\b.*\bthat|that\b.*\bor\b.*\bthis|one\b.*\bthe\s+other|whichever|pick\s+a\s+side|choose\s+any|your\s+choice|you\s+decide|any\s+hand\s+gesture)\b"#),
        Rule("explanation",
             #"骨骼|肌腱|解剖|生理|纹理|纹路|原理|风险|隐患|含义|定义|教程|讲解|介绍|描述|科普|我(?:记得|想起|曾)|小时候|看过|听说|(?:小说|故事|电影|视频|动画)里|令人|让人|(?:老师|同学|学生|队友|演员|朋友|孩子)(?:让|叫|教|要求|说)"#,
             #"\b(?:anatomy|anatomical|skeletal|physiology|tendons?|ligaments?|texture|hazards?|risks?|significance|meaning|definition|tutorial|explain|describe|structure|makes\s+people\s+feel|(?:in|from)\s+(?:a|the)\s+(?:story|film|movie|video)|(?:teacher|student|teammate|actor|friend)\s+(?:told|asked|made|showed|said|watched))\b"#),
        Rule("computer",
             #"面板|侧栏|标签页|工具栏|图层|编辑器|界面|终端|滚动条|指针|触控板|光标|菜单|目录|字体"#,
             #"\b(?:toolbar|tabs?|sidebar|trackpad|touchpad|cursor|layer\s+list|editor|menu|interface|terminal|font|scroll\s*bar|panel|folder|directory|console)\b"#),
        Rule("unspecifiedAction",
             #"^(?:请|麻烦|星芽|你|让|把|给|用|稍微|就|来|做|些|个)*(?:(?:左|右|双|两侧|两边)?(?:手|手臂|胳膊|头部|头|羽翼|翅膀|身子|身体)(?:稍微)?(?:来个动作|做个动作|做点动作|活动一下|动动|动一动|动一下|摆个姿势)|(?:动动|动一动|动一下|活动一下)(?:左|右|双|两侧|两边)?(?:手|手臂|胳膊|头部|头|羽翼|翅膀|身子|身体)|(?:做|来)个(?:头部|手部|身体|翅膀)动作)(?:吧|呀|啊|就行|一点|一下|[。！!])*$"#,
             #"^(?:please\s+|kindly\s+)?(?:(?:do\s+something\s+with|move|make\s+a\s+motion\s+with|gesture\s+with)\s+(?:(?:your|a|an|one|the|left|right)\s+)*(?:arm|hand|wing|head|body)s?(?:\s+(?:a\s+little|a\s+bit|slightly|somehow))?|make\s+(?:some\s+sort\s+of\s+|a\s+)(?:hand|head|arm|wing)\s+gesture)[.!]?$"#)
    ]

    // Broad action classes used only to detect clearly distinct verbs on both
    // sides of a clause separator. Related wording in one motion (open palm and
    // straighten fingers, fold wings and tuck them in) stays in the same class.
    private static let actionKinds: [Rule] = [
        Rule("raise",#"抬|举|扬起|升高"#, #"\b(?:rais(?:e|es|ing|ed)|lift(?:s|ing|ed)?|hoist(?:s|ing|ed)?|elevat(?:e|es|ing|ed))\b"#),
        Rule("wave",#"挥|摆手|摇手|招手|问好|致意"#, #"\b(?:wav(?:e|es|ing|ed)|waggl(?:e|es|ing|ed)|swing(?:s|ing)?|greet(?:s|ing|ed)?)\b"#),
        Rule("extend",#"伸平|伸直|外展|伸展|张开|展开|摊开|(?:手|掌|翼|翅).*打开|打开.*(?:手|掌|翼|翅)|分开指"#, #"\b(?:spread(?:s|ing)?|stretch(?:es|ing|ed)?|extend(?:s|ing|ed)?|open(?:s|ing|ed)?|unfold(?:s|ing|ed)?|unfurl(?:s|ing|ed)?|straighten(?:s|ing|ed)?|splay(?:s|ing|ed)?)\b"#),
        Rule("bend",#"弯肘|屈肘|弯曲|折起小臂"#, #"\b(?:bend(?:s|ing)?|flex(?:es|ing|ed)?|curl(?:s|ing|ed)?)\b"#),
        Rule("fist",#"握|攥|捏紧|收拳|拳头"#, #"\b(?:clench(?:es|ing|ed)?|fist(?:s)?|squeez(?:e|es|ing|ed))\b"#),
        Rule("sign",#"比耶|剪刀手|竖拇|翘拇|点赞|胜利手势"#, #"\b(?:peace\s+sign|victory\s+sign|thumbs?[- ]up|approval\s+gesture)\b"#),
        Rule("nod",#"点头|颔首"#, #"\b(?:nod(?:s|ding|ded)?|dip(?:s|ping|ped)?\s+(?:your\s+)?head)\b"#),
        Rule("bow",#"鞠躬|弯腰|行礼|躬身|俯身"#, #"\b(?:bow(?:s|ing|ed)?|incline(?:s|d)?\s+(?:your\s+)?torso)\b"#),
        Rule("squat",#"下蹲|蹲低|蹲下|屈膝|屈腿|重心降低"#, #"\b(?:squat(?:s|ting|ted)?|crouch(?:es|ing|ed)?|bend(?:s|ing)?\s+(?:your\s+)?knees)\b"#),
        Rule("jump",#"跳|跃|蹦|腾空"#, #"\b(?:jump(?:s|ing|ed)?|hop(?:s|ping|ped)?|leap(?:s|ing|ed)?|bounce(?:s|d)?)\b"#),
        Rule("look",#"转头|看向|望向|朝.*看|目光移|眼神投"#, #"\b(?:look(?:s|ing|ed)?|glance(?:s|d)?|gaze|turn(?:s|ing|ed)?\s+(?:your\s+)?head)\b"#),
        Rule("tilt",#"歪头|偏头|侧倾|头.*歪|头.*偏"#, #"\b(?:tilt(?:s|ing|ed)?|cock(?:s|ing|ed)?|slant(?:s|ing|ed)?|lean(?:s|ing|ed)?\s+(?:your\s+)?head)\b"#),
        Rule("blink",#"眨|闭眼|闭.*眼|眼.*闭"#, #"\b(?:blink(?:s|ing|ed)?|wink(?:s|ing|ed)?|close(?:s|d)?\s+(?:your\s+)?(?:\w+\s+)?eyelid(?:s)?)\b"#),
        Rule("smile",#"微笑|笑|嘴角扬"#, #"\b(?:smil(?:e|es|ing|ed)|grin(?:s|ning|ned)?)\b"#),
        Rule("fold",#"收翼|收翅|收拢|折回|折叠|合拢双翼|两翼闭合"#, #"\b(?:fold(?:s|ing|ed)?|tuck(?:s|ing|ed)?|retract(?:s|ing|ed)?|close(?:s|d)?\s+(?:the\s+|your\s+)?wings?)\b"#),
        Rule("flap",#"扇|振翅|振翼|拍打.*翼|扑腾|扑动"#, #"\b(?:flap(?:s|ping|ped)?|flutter(?:s|ing|ed)?|beat(?:s|ing)?\s+(?:the\s+|your\s+)?(?:air|wings?))\b"#),
        Rule("recline",#"躺|仰卧|平卧|卧倒"#, #"\b(?:lie\s+down|lying\s+down|reclin(?:e|es|ing|ed)|lie\s+flat)\b"#),
        Rule("palms",#"合掌|合十|并拢.*掌|掌.*并拢|掌.*合拢"#, #"\b(?:(?:press|join|bring)(?:ing|s)?\b.*\bpalms?\b|palms?\b.*\btogether)\b"#)
    ]
    private static let chineseJoin = try! NSRegularExpression(pattern: #"同时|顺便|顺带|兼做?|随后|接着|然后|再|并且|并(?!拢)|而且|之后|以后|完了|后|一边"#)
    private static let englishJoin = try! NSRegularExpression(pattern: #"\b(?:and|also|plus|while|then|before|after|afterward|afterwards|followed\s+by|as\s+well\s+as)\b"#)

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) != nil
    }
    private static func kinds(_ text: String, chinese: Bool) -> Set<String> {
        Set(actionKinds.compactMap { matches(chinese ? $0.chinese : $0.english,text) ? $0.reason:nil })
    }
    static func rejectReason(_ raw: String, language: NLLanguage) -> String? {
        // The original semantic gate owns malformed/overlength input rejection.
        // Do not run extra regex work over an unbounded raw string.
        guard raw.utf8.count <= 360 else { return nil }
        let text = raw.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        let chinese = language == .simplifiedChinese
        for rule in rules where matches(chinese ? rule.chinese : rule.english,text) {
            return rule.reason
        }
        let join = chinese ? chineseJoin : englishJoin
        for match in join.matches(in:text,range:NSRange(text.startIndex..<text.endIndex,in:text)) {
            guard let range = Range(match.range,in:text) else { continue }
            let prior = kinds(String(text[..<range.lowerBound]),chinese:chinese)
            let next = kinds(String(text[range.upperBound...]),chinese:chinese)
            if !prior.isEmpty && !next.isEmpty && prior.isDisjoint(with:next) {
                return "multipleActions"
            }
        }
        return nil
    }
}
