import AppKit

enum StrokeIntent:Equatable {
    case teach,guess,explain,count,invent
    case reproduce(Int?,LiveReachHand?)
    static func parse(_ text:String)->StrokeIntent? {
        guard !text.isEmpty,text.utf8.count<190 else{return nil}
        let key=DialogueKey(text),s=key.words
        switch s {
        case "教你画一笔","教你画画","我教你画一笔","跟我学画画","跟我学画一笔","打开画板","打开笔迹学习","open the drawing pad","learn a stroke","learn my drawing","let me teach you a stroke","let me teach you to draw":return .teach
        case "猜后半笔","猜猜后半笔","猜我的笔迹","我画开头你来猜","guess my stroke","guess the rest of my stroke","guess the rest of my drawing":return .guess
        case "你怎么学会这笔的","你是怎么学画的","你怎么学画的","你怎么学会画的","how did you learn my drawing","how did you learn this stroke":return .explain
        case "混合创作","把我教的笔迹融合一下","用我的笔迹自由发挥","用我教的图案自由发挥","mix my strokes","create a drawing from my strokes","combine my drawings":return .invent
        case "你记住了几笔","你记住几笔了","你学会几笔了","how many strokes have you saved","how many drawings do you remember":return .count
        default:break
        }
        let input=text.lowercased().trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"!！。.,，")))
        guard !input.contains("?"),!input.contains("？") else{return nil}
        if key.english {
            guard s.contains("draw") || s.contains("trace") || s.contains("finish") else{return nil}
            let parts=[" with your left hand"," with the left hand"," with your right hand"," with the right hand"]
            let suffix=parts.first{s.hasSuffix($0)}
            let side:LiveReachHand?=suffix.map{$0.contains("left") ? .left:.right}
            let body=String(s.dropLast(suffix?.count ?? 0))
            if ["draw what i taught you","draw my stroke","draw my drawing","trace my stroke","finish my drawing","draw the stroke you learned"].contains(body){return .reproduce(nil,side)}
            for (i,value) in ["one","two","three","four","five","six"].enumerated(){
                if ["draw stroke "+value,"draw stroke "+String(i+1),"draw saved stroke "+value,"draw my stroke "+value].contains(body){return .reproduce(i,side)}
            }
            return nil
        }
        guard s.contains("画") || s.contains("补完") else{return nil}
        let side:LiveReachHand?,payload:String
        if s.hasPrefix("用左手") || s.hasPrefix("用右手"){
            side=s.hasPrefix("用左手") ? .left:.right;payload=String(s.dropFirst(3))
        }else if s.hasPrefix("左手") || s.hasPrefix("右手"){
            side=s.hasPrefix("左手") ? .left:.right;payload=String(s.dropFirst(2))
        }else{side=nil;payload=s}
        if ["画我教你的","画我教你的图案","画我教你的这一笔","画你刚学的","画刚学的图案","画刚才这一笔","画我的笔迹","补完这一笔","画你猜的那一笔"].contains(payload){return .reproduce(nil,side)}
        for (i,ch) in ["一","二","三","四","五","六"].enumerated(){
            for marker in [ch,String(i+1)] {
                if ["画第"+marker+"笔","画我教你的第"+marker+"笔","画保存的第"+marker+"笔"].contains(payload){return .reproduce(i,side)}
            }
        }
        return nil
    }
}

extension Companion {
    @objc func openStrokeStudio(){
        pet.cortex.panel.hide();goalPanel.hide();pet.fly.monitor.hide()
        strokes.show()
    }
    func handleStrokeLesson(_ text:String,key:DialogueKey,spoken:Bool,fast:String,veto:Bool)->Bool {
        guard let request=StrokeIntent.parse(text),!pet.busy else{return false}
        let en=key.english
        stopSpeaking();choices.cancel();mind?.dismissInvitation();write(spoken ? "语音":"你",text)
        let answer:String
        if spoken && (veto || (!fast.isEmpty && StrokeIntent.parse(fast) != request)) {
            answer=en ? "Could you repeat the drawing request?":"我没听清要画哪一笔，请再说一遍。"
        } else {
            switch request {
            case .teach:
                openStrokeStudio()
                answer=en ? "Hold and drag inside the square, then release. I'll learn one continuous line.":"按住鼠标在方格里画一笔，松开我就学。"
            case .guess:
                pet.cortex.panel.hide();goalPanel.hide();pet.fly.monitor.hide()
                strokes.show(guess:true)
                if strokes.book.count==0 {answer=en ? "Save a stroke first, then let me guess.":"先教我一笔并保存，再来让我猜。"}
                else {answer=en ? "Draw part of a saved stroke. I'll show a guess before I move.":"画一笔的开头，我先猜，等你选手再画。"}
            case .invent:
                openStrokeStudio()
                answer=strokes.invent(en:en)
            case .reproduce(let i,let side):
                userIntent?(text)
                let hand=side ?? (pet.cortex.drive.gaze>0.15 ? .left:.right)
                answer=strokes.play(hand,slot:i,en:en)
            case .count:
                let n=strokes.book.count
                answer=en ? "I have \(n) saved out of six slots.":"我在这台 Mac 上记住了 \(n) 笔，最多能存六笔。"
            case .explain:
                answer=en ? "From one example I fit a movement model with 32 smooth basis functions. The weights let me reconstruct the curve and perform it with either hand.":"我从一笔示范里学一组运动方程，用 32 个高斯基函数拟合弯曲的部分。换只手也能按这些参数重新生成路线。"
            }
        }
        write("星芽",answer);status.stringValue="笔迹学习 · 本机"
        if !pet.busy {say(answer,monitorTurn:spoken)}
        return true
    }
}
