import AppKit

enum PlayRequest:Equatable {
    case start,stop,again,reason,score,manual,vision
    case hand(PlaySign),display(PlayHand.Sign)
    case follow,release,forecast,repeatLast
    static func parse(_ raw:String,match:Bool)->PlayRequest? {
        let value=raw.precomposedStringWithCompatibilityMapping.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
        guard value.utf8.count<=180,!value.contains(where:{$0.isNewline || "@!|;<>".contains($0)}),
              !value.isEmpty else{return nil}
        let key=value.filter{$0.isLetter || $0.isNumber}
        if match {
            switch key {
            case "这一局你为什么这么出","刚才为什么出这个","你刚才为什么这么出","你为什么出这个","为什么出这个","解释这局","为什么这么出",
                 "whydidyoupickthat","whythatmove","whydidyouchoosethatmove","explainthisround":return .reason
            case "猜拳比分","比分多少","现在几比几","我们谁赢了","比分","whatsthescore","score","whoswinning","howarewedoing":return .score
            default:break
            }
        }
        guard !value.contains("?") else{return nil}
        switch key {
        case "猜拳","来猜拳","一起猜拳","和我猜拳","石头剪刀布","我们来猜拳","我们玩石头剪刀布","玩石头剪刀布","开始猜拳",
             "playrockpaperscissors","letsplayrockpaperscissors","rockpaperscissors","startrps":return .start
        case "结束猜拳","停止猜拳","退出猜拳","stoprockpaperscissors","endrockpaperscissors","stoprps":return .stop
        case "跟我做手势","模仿我的手势","照着我的手势做","跟着我的手势做","copymyhandsigns","copymygestures","mirrormygestures":return .follow
        case "停止模仿手势","别再模仿手势","停止跟做","stopcopyingmygestures","stopmirroringmygestures":return .release
        case "把你猜的手势做出来","做出你猜的下一手","比出你猜的手势","比划你猜的下一手","比出你猜的下一手",
             "showmeyournextgestureprediction","showmeyourpredictedgesture","showyourguess":return .forecast
        case "做我刚才的手势","模仿我刚才的手势","比出我刚才的手势","比出我上一个手势",
             "copymylastgesture","showmemylastgesture":return .repeatLast
        case "右手比耶","用右手比耶","右手比个耶","右手做剪刀手","给我比个耶","比个耶","比耶","右手比剪刀","makeapeacesign","showmeapeacesign","makeavsignwithyourrighthand":return .display(.scissors)
        case "右手举起握拳","右手比石头","举起右拳","举起右手握拳","showmeyourrightfist","raiseyourrightfist":return .display(.rock)
        case "右手比布","举起右手张开手掌","向我展示右手掌","右手张掌给我看","showmeyourrightpalm","holdupyourrightpalm":return .display(.paper)
        case "举起右手伸出食指","右手比一","右手伸出食指给我看","holdupyourrightindexfinger","raiseyourrightindexfinger":return .display(.point)
        default:break
        }
        guard match else{return nil}
        switch key {
        case "下一局","再来一局","再来一轮","再猜一局","再来一把","下一把","nextround","anotherround","playagain":return .again
        case "用手势猜拳","用相机猜拳","切到手势猜拳","playwithgestures","usehandgestures":return .vision
        case "切到按钮猜拳","用按钮猜拳","usebuttons","playwithbuttons":return .manual
        case "石头","我出石头","出石头","rock","ichooserock","iplayrock":return .hand(.rock)
        case "剪刀","我出剪刀","出剪刀","scissors","ichoosescissors","iplayscissors":return .hand(.scissors)
        case "布","我出布","出布","paper","ichoosepaper","iplaypaper":return .hand(.paper)
        default:return nil
        }
    }
    var destructiveOrPhysical:Bool {
        switch self {case .score,.reason,.stop,.release:return false;default:return true}
    }
}
extension PlayHand.Sign {
    init(_ hand:PlaySign){
        switch hand {case .rock:self = .rock;case .paper:self = .paper;case .scissors:self = .scissors}
    }
    init(_ hand:VisionHandGesture){
        switch hand {case .openPalm:self = .paper;case .fist:self = .rock;case .peace:self = .scissors;case .point:self = .point}
    }
    var observed:VisionHandGesture {
        switch self {case .paper:return .openPalm;case .rock:return .fist;case .scissors:return .peace;case .point:return .point}
    }
}
extension Companion {
    @objc func openHandMatch(){
        let s=playCoach.open(english:false)
        if !playCoach.active {
            if !chat.isVisible && !pet.testing {show()}
            status.stringValue=s
        }
    }
    @objc func dismissHandMatch(){playCoach.finish()}
    @discardableResult func considerPlay(_ raw:String,spoken:Bool,quick:String,nativeFinal:Bool)->Bool{
        guard let request=PlayRequest.parse(raw,match:playCoach.active) else{return false}
        let en=DialogueKey(raw).english
        let reply:String
        let verified=nativeFinal && PlayRequest.parse(quick,match:playCoach.active)==request
        let ambiguousSingle=raw.trimmingCharacters(in:.whitespacesAndNewlines)=="布"
        if spoken && request.destructiveOrPhysical && (!verified || ambiguousSingle) {
            reply=en ? "I couldn't confirm that. You can use the buttons or type it." :
              "这句没有核对清楚。你可以打字或点按钮，出布请说「我出布」。"
        }else{
            reply=playCoach.respond(request,en:en)
        }
        lastLocaleEnglish=en
        write(spoken ? "语音":"你",raw);write("星芽",reply)
        if !pet.busy {
            stopSpeaking()
            status.stringValue=playCoach.active ? "猜拳 · 本机":"手势 · 本机"
            if !pet.testing {say(reply,monitorTurn:spoken)}
        }
        return true
    }
}
