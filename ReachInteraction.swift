import Cocoa

enum LiveReachRequest:Equatable {
    case cursor(LiveReachHand?),finger(LiveReachHand?),stop
    static func parse(_ key:String)->LiveReachRequest?{
        switch key{
        case "停止跟随","停下跟随","别跟了","停止手指跟随","放下跟随的手","stop tracking","stop following","stop following my finger","stop following my cursor","stop pointing":return .stop
        case "跟随鼠标","跟着我的鼠标","跟着鼠标","跟着我的光标","手指跟着鼠标","指着我的鼠标","指向我的鼠标","伸手跟着我的鼠标","伸手跟随鼠标","伸手跟着鼠标","follow my cursor","point at my cursor","follow my pointer","follow my mouse","trace my pointer":return .cursor(nil)
        case "跟着我的手指","跟随我的手指","跟着我的指尖","跟着我的食指","模仿我的食指","手指跟着我","用手指跟着我","follow my finger","follow my fingertip","mirror my fingertip":return .finger(nil)
        default:break
        }
        for h in [LiveReachHand.left,.right]{
            let zh=h == .left ? "左手":"右手",en=h == .left ? "left":"right"
            for prefix in [zh,"用"+zh,"伸出"+zh] where key.hasPrefix(prefix) {
                let target=String(key.dropFirst(prefix.count))
                if ["跟随鼠标","跟着鼠标","跟着我的鼠标","指向鼠标","指向我的鼠标","跟着我的光标"].contains(target){return .cursor(h)}
                if ["跟着我的食指","跟着我的手指","跟随我的手指","跟着我的指尖"].contains(target){return .finger(h)}
            }
            if ["follow my cursor with your "+en+" hand","point at my cursor with your "+en+" hand","use your "+en+" hand to follow my cursor"].contains(key){return .cursor(h)}
            if ["follow my finger with your "+en+" hand","follow my fingertip with your "+en+" hand"].contains(key){return .finger(h)}
        }
        return nil
    }
}

extension Companion {
    func respondToReach(_ request:LiveReachRequest,english en:Bool)->String {
        guard request != .stop else{
            if pet.reach.engaged {pet.reach.stop();revision+=1;lastCommandAt=now()}
            return en ? "Okay.":"好。"
        }
        guard !pet.busy,!pet.drag,!pet.arms.active,!pet.rest.engaged,!pet.sword.engaged,!pet.examining,
              !lesson.enabled,!signals.teaching,sequence.queue.isEmpty,!portraitMode else{
            return en ? "I need to be standing in full-body view with both hands free.":"请先让我站好、空出双手，并切回全身显示。"
        }
        let target:ReachGuidance.Source,side:LiveReachHand
        switch request{
        case .stop:return ""
        case .cursor(let chosen):
            target = .cursor
            let x=pet.testing ? pet.panel.frame.midX:NSEvent.mouseLocation.x
            side=chosen ?? (x>pet.panel.frame.midX ? .left:.right)
        case .finger(let chosen):
            guard sight.active else{return en ? "Turn on Vision first, then ask me to follow your finger.":"先在聊天窗点「开启视觉」，再对我说「跟着我的指尖」。"}
            target = .fingertip;side=chosen ?? .right
        }
        objectStudy.abortForMovement()
        choices.cancel();mind?.dismissInvitation();mind?.stopPresentation()
        mind?.motionPrediction.interrupt();signals.reset();context.reset();taste.reset();lastDemonstration=nil
        revision+=1;lastCommandAt=now()
        if pet.reach.source != target || pet.reach.hand != side {
            pet.halt();pet.nap=false
            if !pet.testing && !pet.panel.isVisible {pet.home()}
            pet.reach.start(target,hand:side,at:now())
        }
        if target == .fingertip {
            return en ? "Keep one hand in view and move your index finger.":"只伸出一只手，在镜头里慢慢移动食指。"
        }
        return en ? "Move the pointer in front of my chest. Say “stop following” to finish.":"在我胸前移动鼠标试试。说「停止跟随」就能结束。"
    }
    func considerReach(_ text:String,key:DialogueKey,spoken:Bool,fast:String,veto:Bool)->Bool {
        guard let command=LiveReachRequest.parse(key.words) else{return false}
        guard !pet.busy || command == .stop else{return false}
        stopSpeaking();write(spoken ? "语音":"你",text)
        if command != .stop && spoken && (veto || (!fast.isEmpty && LiveReachRequest.parse(DialogueKey(fast).words) != command)){
            write("星芽",key.english ? "Please repeat that.":"没听清，请再说一遍。");return true
        }
        userIntent?(text)
        let answer=respondToReach(command,english:key.english)
        write("星芽",answer);status.stringValue=pet.reach.engaged ? pet.reach.description:"眼手跟随"
        if !pet.busy {say(answer,monitorTurn:spoken)}
        return true
    }
    @objc func reachSelection(_ sender:NSMenuItem){
        let commands:[LiveReachRequest]=[.cursor(.left),.cursor(.right),.finger(.left),.finger(.right),.stop]
        guard commands.indices.contains(sender.tag) else{return}
        let command=commands[sender.tag]
        if pet.busy && command != .stop {return}
        stopSpeaking();autonomousInterruption?()
        let line=respondToReach(command,english:lastLocaleEnglish)
        let needsHelp=command != .stop && !pet.reach.engaged
        if needsHelp && !chat.isVisible {show()}
        if chat.isVisible {write("星芽",line)}
        status.stringValue=pet.reach.engaged ? pet.reach.description:"眼手跟随"
    }
    func addReachMenu(){
        let sub=NSMenu()
        menu.addItem(withTitle:"眼手跟随",action:nil,keyEquivalent:"").submenu=sub
        for (i,title) in ["左手跟随鼠标","右手跟随鼠标","左手跟随镜头中的食指","右手跟随镜头中的食指","停止跟随"].enumerated(){
            if i==4 {sub.addItem(.separator())}
            let item=sub.addItem(withTitle:title,action:#selector(reachSelection(_:)),keyEquivalent:"")
            item.tag=i;item.target=self
        }
    }
}
