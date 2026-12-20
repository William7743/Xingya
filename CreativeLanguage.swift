import Foundation

enum CreativeLanguage:Equatable {
    case invent,why,rate(Bool),save,clear,explain,progress,recall,plan,agree
    static func read(_ s:String)->Self? {
        switch s {
        case "自己编一段舞","自己编支舞","自己编舞","自己编一支舞","你来编舞","自己编段双手动作","自己编一段双手动作","你自己编一段","即兴跳支舞","即兴跳一段","即兴跳一支舞","用你的脑电编舞","按你的想法编舞","自己想一段双手动作","improvise a dance","improvise a hand dance","choreograph something","invent a dance","make up a dance","make up your own dance","make up your own hand dance","create your own dance":return .invent
        case "你为什么选这个动作","为什么选这段舞","你为什么这么跳","你为什么这样编舞","这段舞怎么想的","你怎么想到这段舞的","你怎么想到这个动作的","为什么这样编舞","why this dance","why did you choose this dance","how did you invent that dance","how did you choose this dance":return .why
        case "喜欢这段舞","喜欢这支舞","喜欢这段编舞","我喜欢这段编舞","我喜欢这段舞","我喜欢这支舞","这段舞很棒","i liked this dance","i like this dance","i loved that dance","i like that dance","i liked that dance":return .rate(true)
        case "不喜欢这段舞","不太喜欢这段舞","我不喜欢这段编舞","这段编舞我不喜欢","我不喜欢这支舞","我不太喜欢这段舞","我不喜欢这段舞","i did not like that dance","i don't like this dance","i didn't like that dance","i dislike this dance":return .rate(false)
        case "记住编舞喜好","记住我的编舞喜好","保存编舞喜好","remember my dance preferences","save my dance preferences":return .save
        case "忘记编舞喜好","清空编舞喜好","清空我的编舞喜好","forget my dance preferences","clear my dance preferences":return .clear
        case "你知道我喜欢什么舞吗","我喜欢什么样的舞","我喜欢什么样的动作","我的编舞喜好","what kind of dance do i like","what dances do i like","what are my dance preferences":return .explain
        case "这次进步了吗","和上次比呢","这次比上次好了吗","刚才有进步吗","你学到了什么","你有进步吗","你有什么新发现","你最近有什么发现","你最近学到了什么","有进步吗","did you improve","have you improved","what did you learn recently","what did you discover","did you get better":return .progress
        case "回想一下刚才发生了什么","回忆一下刚才的练习","刚才练了什么","你最近练了什么","你刚刚练了什么","最近练得怎么样","你还记得刚才的练习吗","what did you practice","what have you been practicing","recall your last practice","what have you practiced recently":return .recall
        case "你有什么想法","你接下来想做什么","你有什么新想法","你自己想做什么","你有什么想做的","你想试什么","下一步想做什么","你想怎么改进","你想挑战什么","你自己想干什么","你下一步想干什么","what do you want to try","what do you want to do next","what would you like to try","what's your next idea","what is your next idea","what do you want to practice":return .plan
        case "试试你的想法","按你的想法来","就按你的想法试试","就照你说的试试","试试你刚才的想法","try your idea","try that idea","try your plan":return .agree
        default:return nil
        }
    }
}
