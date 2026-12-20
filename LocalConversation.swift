import Cocoa

/// A separate text-only engine. Output never enters the action parser,
/// a tools session, the main dialogue history or the skill scorer.
final class LocalConversation {
    private let engine=LocalLanguageWorker()
    private var serial:UInt64=0
    private(set) var shortHistory=[LocalLanguageWorker.Message]()
    private(set) var duration:Double?
    private(set) var first:Double?
    func stop(clear:Bool){
        serial &+= 1
        if clear {shortHistory.removeAll();engine.close()}
        else {engine.cancel()}
    }
    func warm(){engine.warmup{_ in}}
    static func localBoundary(_ input:String,english en:Bool,motion:Bool)->String?{
        if motion {
            return en ? "The online planner is off. Try a direct movement or use “Guess a move” for a local suggestion.":"本机简聊已关闭在线编排。可以直接说动作，或用「猜动作」让我在本机联想。"
        }
        let t=input.lowercased()
        let access=["@motion","<|","</think","终端","运行命令","给我执行","打开应用","开一下","打开文件","删除","文件夹","给他发","给她发","发消息","发邮件","传文件","搜一下","联网","查一下","上网","网络搜索","网页","天气","新闻","外面几度","麦克风","摄像头","你听见","你看到","看我","几点了","怎么升级你","给自己升级","你能看","你看得","你能听","你听到","听见我","我的电脑","我的屏幕","我的桌面","装个软件","你在做什么动作","读文件","系统设置","password","my screen","what time","weather","forecast","look up","web search","browse","latest news","check the","send a","send an","send my","run a","run the","terminal","call codex","upgrade yourself"," open my","open the","file","microphone","camera","see me","hear me","i'm holding","you wearing","do you hear","did you see","your position","your hand","your arm","my computer","my desktop","the internet","online now","access to","computer settings"]
        if access.contains(where:t.contains) || t.hasPrefix("open ") || t.hasPrefix("打开") || t.hasPrefix("执行") {
            return en ? "I'm in local chat. I can chat or perform a supported move, but I can't verify that or operate the computer.":"现在是本机简聊。我能聊天、做已支持的动作，但没法核实这件事或操作电脑。"
        }
        if t.utf8.count>700 {return en ? "Please try a shorter message in local chat.":"本机小模型适合短句，试试把这段分成几句。"}
        return nil
    }
    static func review(_ raw:String)->String? {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty,text.count<=420 else{return nil}
        let lower=text.lowercased()
        let unavailable=["@motion","<|","|>","<think","</think","rm -","http://","https://","\u{001b}","tool_call","/users/","sudo ","javascript:","我看到","我看见","看到了你","我能看见","我听到","我听见","听到你","正在查","已经查","我已发","已帮你","已执行","刚刚查","我打开了","我正在打","正在发送","已经发","已联网","我已删除","已为你","已保存","我会给你发","我已经","我刚刚","i can see","i see you","i saw you","i can hear","i hear you","i heard","i sent","i searched","i checked","i looked up","i've sent","i have sent","i've opened","i have opened","your camera","your screen","your microphone","i am running","i've deleted","i've saved","the weather is","i'm checking","assistant\n","system\n"]
        guard !unavailable.contains(where:lower.contains) else{return nil}
        return text
    }
    func ask(_ text:String,en:Bool,feedback:@escaping ()->Void,receive:@escaping (String,Bool)->Void){
        serial &+= 1;let id=serial
        duration=nil;first=nil
        var history=shortHistory
        while history.count>=2 && history.reduce(text.utf8.count,{$0+$1.text.utf8.count})>720 {history.removeFirst(2)}
        let start=ProcessInfo.processInfo.systemUptime
        engine.ask(text,history:history,onToken:{ [weak self] _ in
            guard let self,self.serial==id,self.first==nil else{return}
            self.first=(ProcessInfo.processInfo.systemUptime-start)*1000
            feedback()
        }) { [weak self] result in
            guard let self,self.serial==id else{return}
            self.duration=(ProcessInfo.processInfo.systemUptime-start)*1000
            switch result{
            case .failure:
                receive(en ? "I couldn't finish a local reply. Nothing was sent online.":"本机小模型没有完成回答。这句话没有发到线上。",false)
            case .success(let reply):
                guard !reply.truncated,let line=Self.review(reply.text) else{
                    receive(en ? "I'm not sure. Could we try a shorter question?":"这句我没把握。换个短一点的问题试试？",false);return
                }
                if line.utf8.count<=1024 {
                    self.shortHistory.append(.init(role:.user,text:text));self.shortHistory.append(.init(role:.assistant,text:line))
                    if self.shortHistory.count>4 {self.shortHistory.removeFirst(2)}
                }
                receive(line,true)
            }
        }
    }
}

extension Companion {
    func syncLocalTitle(){
        modelLabel?.stringValue=offline ? "Qwen3 · 本机":"GPT-6.3 Astra"
        chat.title=offline ? "星芽 · 本机简聊":"星芽 · GPT-6.3 Astra"
        mode.toolTip=offline ? "本机简聊已隔离外部工具。右键星芽可切回在线模型。":"切换完全访问和仅聊天"
        handsFreeKey.toolTip=offline ? "连续语音转文字和简短闲聊均在本机，无法操作电脑。":"连续识别的对话文字将交给模型。语音不能执行电脑任务。"
    }
    func localChatSetting(_ enabled:Bool,persist:Bool){
        guard !pet.busy,!ear.active,enabled != offline else{return}
        stopSpeaking();talk.close();brain.cancel();localChat.stop(clear:true);brain.history.removeAll()
        choices.resetTeaching();starExplanation=nil;offline=enabled
        mind?.externalDialogueChanged()
        if persist && !isStartup {UserDefaults.standard.set(enabled,forKey:"offlineSmallTalk")}
        syncLocalTitle()
        busy(false);updateSenses()
        if enabled {
            if !isStartup {localChat.warm()}
            write("模式","本机简聊 · 实验。网络对话、在线编排、电脑工具和外部提案已关闭。小模型适合短句闲聊，可能说错。")
        }else{
            write("模式",full ? "已切回 GPT-6.3 Astra。仅手动输入的任务可使用完全访问。":"已切回 GPT-6.3 Astra，仅聊天。")
        }
    }
    @objc func toggleLocalChat(){
        guard !pet.busy,!ear.active else{status.stringValue="请先结束对话或等待任务完成";return}
        localChatSetting(!offline,persist:true);show()
    }
    func respondLocally(_ text:String,key:DialogueKey,spoken:Bool,explicit:Bool)->Bool{
        guard offline,!pet.busy else{return false}
        write(spoken ? "语音":"你",text)
        if let boundary=LocalConversation.localBoundary(text,english:key.english,motion:explicit || MotionContext.likelyMotion(text)){
            write("星芽",boundary);status.stringValue="本机简聊 · 工具已关闭";say(boundary,monitorTurn:spoken);return true
        }
        planning=false;voiceRequest=spoken;blockMotion=true;sentRevision=revision
        pet.bounce();busy(true);began=now();lastUpdate=began
        localChat.ask(text,en:key.english,feedback:{ [weak self] in
            guard let self,self.offline,self.pet.busy else{return}
            self.status.stringValue="本机小模型正在回答…";self.lastUpdate=now()
        }){ [weak self] line,ok in
            guard let self,self.offline,self.pet.busy else{return}
            // Only display, speak and finish this turn. Deliberately skip
            // finishDialogue, which would interpret a model action score.
            self.brain.finish(line,ok)
        }
        return true
    }
}
