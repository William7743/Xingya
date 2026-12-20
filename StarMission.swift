import AppKit

/// Restricted conversational access to this particular virtual field.
enum StarMission:Equatable {
    case show,begin,change,stop,clear,explain,destination(StarVector),inertia(Bool),whyInertia
    static func recognize(_ key:DialogueKey)->Self?{
        let word=key.words
        switch word {
        case "惯性星风","开启惯性星风","切到惯性星风","换成惯性星风","试试惯性星风","enable star inertia","use inertial wind","use inertial star wind":return .inertia(true)
        case "普通星风","回到普通星风","切到普通星风","关闭惯性星风","disable star inertia","use ordinary wind","use ordinary star wind":return .inertia(false)
        case "上一笔有影响吗","上一笔有用吗","上一笔有多大影响","之前的动作还有影响吗","你怎么知道有惯性","你发现惯性了吗","你在比较哪种预测","does the previous stroke matter","did my last gesture matter","how do you know about inertia":return .whyInertia
        case "打开星图","打开送星星回家","星光实验","打开星光实验","open the star map","open star map","show the star map":return .show
        case "送星星回家","送星回家","把星星送回家","试着送星星回家","引导星星","把星星送进星环","再送一颗星","换个星环再试","send the star home","guide the star home","bring the star home","move the star to the ring","guide another star":return .begin
        case "换星风","换个星风","改变星风","换一个星风","换个风向","换一下星风","change the star wind","change the wind","switch the star wind":return .change
        case "停止送星","停下送星","停止送星星","别推星星了","停止星光实验","stop guiding the star","stop moving the star","stop the star":return .stop
        case "忘记星风","忘记星风经验","清空星风经验","forget the star wind","clear star experience":return .clear
        case "星星怎么动","你为什么又试了一次","为什么又试了一次","为什么再试一笔","星星送到了吗","你怎么知道星星会往哪走","你怎么推的星星","你学会星风了吗","你刚才怎么推的","你怎么送星星回家","星风有什么变化","你怎么发现星风变了","说说星风","why did you try again","what did you learn about the star","how did you move the star","did the star reach the ring","what happened to the star","how do you move the star":return .explain
        default:break
        }
        let names:[(String,String,Double,Double)]=[
            ("左上角","top left",-0.48,0.48),("右上角","top right",0.48,0.48),
            ("左下角","bottom left",-0.48,-0.48),("右下角","bottom right",0.48,-0.48),
            ("左边","left",-0.65,0),("右边","right",0.65,0),
            ("中间","center",0,0),("正上方","top",0,0.66),("正下方","bottom",0,-0.66)]
        if word.hasPrefix("把星星") || word.hasPrefix("move the star ") || word.hasPrefix("send the star "){
            for (ch,en,x,y) in names {
                if word=="把星星推到"+ch || word=="把星星送到"+ch || word=="把星星送到屏幕"+ch ||
                    word=="move the star to the "+en || word=="send the star to the "+en {
                    return .destination(StarVector(x,y))
                }
            }
        }
        return nil
    }
}

extension Companion {
    @objc func showStarCourse(){
        rewards.interrupt();pairs.interrupt();choices.cancel()
        mind?.dismissInvitation()
        if armLesson.visible && armLesson.active==nil && !armLesson.learning {armLesson.close()}
        starCoach.show()
    }
    func considerStarMission(_ text:String,key:DialogueKey,spoken:Bool,fast:String,nativeFinal:Bool,veto:Bool)->Bool{
        var request=StarMission.recognize(key)
        if request==nil && starCoach.engaged && ["你在想什么","你在做什么","你在练什么","你在学什么","你为什么这么做","what are you thinking","what are you doing","what are you learning"].contains(key.words) {request = .explain}
        let other=spoken ? StarMission.recognize(DialogueKey(fast)):nil
        guard request != nil || other != nil else{return false}
        let en=key.english
        stopSpeaking()
        write(spoken ? "语音":"你",text)
        func respond(_ message:String){
            write("星芽",message)
            status.stringValue="星光实验 · 本机"
            if !pet.testing && !pet.busy {say(message,monitorTurn:spoken)}
        }
        if request == .stop {
            starCoach.stop()
            respond(en ? "I stopped guiding the star.":"我停下了。");return true
        }
        if request == .explain {respond(starCoach.explain(en));return true}
        if request == .whyInertia {respond(starCoach.timeExplanation(en));return true}
        guard let action=request,!text.contains("?"),!text.contains("？") else {
            respond(starCoach.explain(en));return true
        }
        if spoken {
            if case .inertia=action {
                respond(en ? "Please change the wind mode on the star map.":"请在星图里切换普通或惯性模式。");return true
            }
            guard nativeFinal,!veto,action==other,action != .clear,action != .change else{
                respond(en ? "Check the star map. Use the buttons to change the wind or erase my observations.":"请在星图里核对。更换星风和清空经验可以点按钮。");return true
            }
            if action != .show && (!armLesson.hasWeights || !armLesson.directSpeech) {
                respond(en ? "Open the star map and click Start. Spoken routes require direct voice control in Reach Practice.":"请在星图里点开始。要直接用语音推动星星，请先学会伸手，再勾选「语音直控路线」。")
                return true
            }
        }
        if action == .show {
            showStarCourse()
            respond(en ? "Pick a destination inside the circle.":"在星图的圆形区域里选个目的地就行。");return true
        }
        guard !starCoach.engaged else{
            respond(en ? "I'm working on the current target. Say stop guiding the star if you want to change it.":"我还在试，想换目标可以先说「停止送星」。");return true
        }
        switch action {
        case .inertia(let on):
            starCoach.mode(on)
            respond(en ? (on ? "Inertial wind. The last stroke influences the next one.":"Ordinary wind. Each gesture acts independently.") : (on ? "切到惯性星风了。上一笔会影响下一笔。":"切到普通星风了。每一笔的作用相互独立。"))
        case .clear:
            starCoach.clear()
            respond(en ? "I cleared this wind mode.":"当前模式的星风经验已经清空。")
        case .change:
            starCoach.changeWind()
            respond(en ? "I kept what I learned. Send the star home again so I can test my prediction.":"我保留了刚才的经验。再说「送星星回家」，我来试试它还管不管用。")
        case .begin,.destination:
            if case .destination(let p)=action {
                if (starCoach.course.star-p).starLength<=StarCourse.tolerance {
                    respond(en ? "The star is already there.":"星星已经在那里了。");return true
                }
                starCoach.handle(.choose(p))
            }
            guard starCoach.begin() else{
                respond(en ? "I need to stand up, sheathe my sword and finish the other exercise first.":"先让我起身、收剑，切到全身，结束其他练习。");return true
            }
            respond(starCoach.preparing ? (en ? "I'll learn how my arm moves, then try the star.":"我先学会伸手，再试着推星星。") :
                    (en ? "I'll try to guide it to the ring.":"我来把它送进星环。"))
        default:break
        }
        return true
    }
}
