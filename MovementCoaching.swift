import Cocoa

extension Companion {
    /// A normal command can use a previously taught pace. Contextual edits are
    /// based on exactly what was just played, so scaling never runs twice.
    @discardableResult func performLocal(_ code:String,words:String,followup:Bool=false)->Bool {
        let previous=context.lastProgram
        if code=="stop" {return acceptMotion(code)}
        if followup {taste.adjusted(code,from:previous)}
        let chosen=followup ? code:taste.begin(code,phrase:words)
        let accepted=acceptMotion(chosen,coaching:true)
        if accepted && !followup {
            mind?.motionPrediction.observe(code,at:ProcessInfo.processInfo.systemUptime)
        }else{mind?.motionPrediction.interrupt()}
        return accepted
    }
    private func keepPreference(_ axis:MovementTaste.Axis,english:Bool)->String {
        switch taste.teach(context.lastProgram,axis) {
        case .needsExample:
            return english ? "Try “wave your left hand”, then “slower” or “smaller”, and then “remember this style”.":"先说「挥左手」，再说「慢一点」或「小一点」。满意了就说「记住这个感觉」。"
        case .couldNotSave:
            return english ? "I couldn't save that preference.":"这次没能保存动作偏好。"
        case .learned(let change):
            rebuild()
            var details=[String]()
            if axis != .amplitude && abs(change.pace-1)>0.018 {
                let n=Int((abs(change.pace-1)*100).rounded())
                details.append(english ? "\(n)% "+(change.pace>1 ? "longer":"shorter"):(change.pace>1 ? "时长增加":"时长缩短")+"\(n)%")
            }
            if axis != .timing && abs(change.extent-1)>0.018 {
                let n=Int((abs(change.extent-1)*100).rounded())
                details.append(english ? "\(n)% "+(change.extent>1 ? "larger":"smaller"):(change.extent>1 ? "幅度增加":"幅度减小")+"\(n)%")
            }
            let detail=details.joined(separator:english ? " and ":"，")
            pet.cortex.reinforce(0.88)
            return english ? "Saved locally. Similar gestures will be about "+detail+".":"已经在本机学会了。以后做类似手势时，"+detail+"左右。"
        }
    }
    func movementCoaching(_ key:DialogueKey,spoken:Bool,fast:String)->String?{
        let en=key.english,phrase=key.words
        let actions:[String:MovementTaste.Axis]=[
            "记住这个节奏":.timing,"记住这个速度":.timing,"以后用这个节奏":.timing,
            "remember this pace":.timing,"keep this pace":.timing,"remember this speed":.timing,
            "记住这个幅度":.amplitude,"以后用这个幅度":.amplitude,"remember this size":.amplitude,
            "记住这个感觉":.both,"记住这个风格":.both,"记住这次调整":.both,"以后都这样挥手":.both,
            "remember this style":.both,"keep this style":.both,"remember that adjustment":.both]
        if let axis=actions[phrase] {
            if spoken && !fast.isEmpty && (SpokenCue.veto(fast) || (actions[DialogueKey(fast).words].map{$0 != axis} ?? false)){
                return en ? "I didn't save that adjustment.":"我没听清，这次没有保存。"
            }
            return keepPreference(axis,english:en)
        }
        if ["你记住了哪些动作偏好","我的动作偏好","你记得我的动作偏好吗","what are my movement preferences","what pace do i like"].contains(phrase){
            let n=taste.cells.count
            if n==0 {return en ? "I haven't learned a preference yet.":"还没有保存节奏或幅度偏好。"}
            return en ? "I have \(n) local motion preferences. You can reset them in My Moves.":"我在本机记住了 \(n) 组动作偏好。右键打开「我的动作库」可以恢复默认。"
        }
        return nil
    }
    @objc func preferenceHelp(){
        show()
        write("星芽","先试「挥左手」，再说「慢一点」或「小一点」。喜欢这次调整就说「记住这个感觉」。也可以只记节奏或幅度。换另一只手时我会试着沿用。明确指定速度、命名回放、示范、触碰、剑术和行走都保留原动作。")
    }
    @objc func eraseTaste(){
        let alert=NSAlert()
        alert.messageText="恢复默认节奏和幅度？"
        alert.informativeText="将移除本机保存的 \(taste.cells.count) 组动作偏好。已命名的动作和练习成果会保留。"
        alert.addButton(withTitle:"取消");alert.addButton(withTitle:"恢复默认")
        if alert.runModal() == .alertSecondButtonReturn {
            status.stringValue=taste.clear() ? "动作偏好已重置":"重置失败，偏好仍保留"
            rebuild()
        }
    }
}
