import Foundation

/// Ground the short explanation in the result returned by the native
/// circuit. No cue strings or inferred user intentions are attached.
extension RewardLesson {
    static func isQuestion(_ text:String)->Bool {
        let s=DialogueKey(text).words
        return ["你刚才怎么猜的","你为什么这么猜","你怎么猜出来的","你为什么选这个动作","为什么选这个","你刚才怎么选的","你怎么推出来的","你为什么没猜","你刚才在想什么","说说你的猜法","why did you pick that","why did you choose that","how did you guess","how did you work that out","why didn't you guess","why did you skip that one"].contains(s)
    }
    func explainChoice(_ english:Bool)->String {
        if practicing {
            return english ? "I'm using a second skeleton to check which wrist rises and which fingers open. I'm only training on the first three pairs.":"我让练习用的骨架先做一遍，看看抬起了哪只手，哪些手指伸开了。我只练前三组，最后一组留给你考我。"
        }
        guard let row=observation else{
            return english ? "I haven't chosen an action in this exercise yet.":"这次练习我还没有选过动作。"
        }
        let name=actions[row.winner],nameEN=actionsEN[row.winner]
        if let factor=row.pair {
            if !factor.chosen {
                if factor.strength<0.45 {
                    return english ? "At least one word didn't activate enough connections I'd practiced. I skipped it.":"至少有一个词没有激起足够多练过的连接，我就先不猜了。"
                }
                if factor.compatible<0.6 {
                    return english ? "Both words may be giving me the same kind of clue. I need both a hand and a gesture.":"两个词好像在提示同一件事。我得弄清楚用哪只手，也得知道做什么手势。"
                }
                return english ? "I couldn't settle on both a side and a gesture. I didn't move or change any weights.":"我还没把哪只手、什么手势都想明白，所以没有动，也没用测验修改连接。"
            }
            let how=english ?
                (factor.route==0 ? "I treated the first word as the hand and the second as the gesture.":"I treated the second word as the hand and the first as the gesture."):
                (factor.route==0 ? "我把第一个词当成左右的线索，第二个词当成手势。":"我把第二个词当成左右的线索，第一个词当成手势。")
            let uncertain=english ? "I'm still sorting out which word steers which part.":"我还在分辨两个词分别管什么。"
            let intro=factor.roleConfidence>=0.70 ? how:uncertain
            let last=english ? (factor.exam ? " This was a test.":" During practice I sometimes explore."):
                (factor.exam ? "这是测验，没改连接。":"练习时我也会试别的可能。")
            return intro+(english ? " I chose to "+nameEN+".":"所以我试了「"+name+"」。")+last
        }
        let spikes=String(row.events)
        let n=String(row.traces)
        if english {
            return "My practice circuit produced "+spikes+" simulated spikes. The group that makes me "+nameEN+" fired twice first. Your rating can affect "+n+" active connections."
        }
        return "刚才练习回路里出现了 "+spikes+" 次模拟放电。「"+name+"」这一组最先放电两次，所以我选了它。这一轮有 "+n+" 条活跃连接能受反馈影响。"
    }
}

