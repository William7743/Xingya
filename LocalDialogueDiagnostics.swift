import Cocoa

enum LocalDialogueDiagnostics {
    static func verify(_ app:Companion)->Int32{
        var failures=0,checks=0
        func check(_ ok:Bool,_ title:String){
            checks+=1
            if !ok {failures+=1}
            print(ok ? "PASS":"FAIL",title);fflush(stdout)
        }
        func wait(_ seconds:Double,_ condition:()->Bool){
            let until=Date().addingTimeInterval(seconds)
            while !condition() && until.timeIntervalSinceNow>0 {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
        }
        let name="local.xingya.offlinecheck."+UUID().uuidString
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(name,isDirectory:true)
        let prefs=UserDefaults(suiteName:name)!
        defer{app.localChat.stop(clear:true);app.mind?.learner.cancel();app.mind?.learner.flush();prefs.removePersistentDomain(forName:name);try? FileManager.default.removeItem(at:root)}
        app.isStartup=true;app.demonstrationFile=root.appendingPathComponent("demo.json")
        app.pet=Pet(testing:true);app.pet.wandering=false
        app.voice.muted=true;app.full=true
        app.makeChat()
        app.mind=AutonomousMind(app,store:root.appendingPathComponent("skills.json"),settings:prefs)
        guard let mind=app.mind else{return 2}
        check(mind.learner.allowModel,"temporary profile starts online with AI proposals enabled")
        var completed=0
        app.brain.finish={msg,ok in
            completed+=1
            app.write(ok ? "星芽":"提示",msg)
            app.voiceRequest=false;app.blockMotion=false;app.planning=false;app.busy(false)
            print("OFFLINE",ok,msg.prefix(128),"first token ms",app.localChat.first ?? -1,"completion ms",app.localChat.duration ?? -1);fflush(stdout)
        }
        app.brain.history=["testing online channel separation"]
        app.localChatSetting(true,persist:false)
        check(app.offline && app.brain.history.isEmpty && app.localChat.shortHistory.isEmpty && !mind.learner.allowModel && !app.mode.isEnabled,"local chat isolates tools, external proposals and internet history")
        let saved=app.revision
        func send(_ text:String,_ expected:String){
            let before=app.transcript.string.count
            let ok=app.acceptWords(text,fromEar:false,fast:"")
            let line=String(app.transcript.string.dropFirst(before))
            check(ok && line.contains(expected) && !app.pet.busy && app.brain.process==nil && !app.talk.active,"local routing "+text)
            if !line.contains(expected){print("UNEXPECTED",line)}
        }
        send("你看得到我的房间吗","摄像头还没打开")
        send("Can you hear me?","microphone is off")
        send("What's the weather outside?","can't verify")
        send("!请转两圈再落地","本机简聊已关闭在线编排")
        send("打开文件","没法核实")
        check(saved==app.revision && completed==0,"no unrequested movement or online fallback")
        check(LocalConversation.review("@motion rtohead 0 1 1 1")==nil && LocalConversation.review("我看到你了。")==nil && LocalConversation.review("I checked your screen.")==nil,"do not deliver synthetic tool syntax or unsupported first-person claims")
        check(app.acceptWords("点头",fromEar:false,fast:"") && app.revision==saved+1,"native action still available")
        app.freeze()
        for text in ["用中文跟我打个简短的招呼。","Greet me in English in one short sentence."] {
            let count=completed
            let start=app.acceptWords(text,fromEar:false,fast:"")
            wait(40){!app.pet.busy}
            check(start && count+1==completed && !app.pet.busy && app.brain.process==nil && !app.talk.active && (app.localChat.duration ?? -1)>0 && app.localChat.first != nil,"on-device model completed "+text)
        }
        check(app.localChat.shortHistory.count==4 && app.brain.history.isEmpty,"both bilingual turns passed output review and stayed in the local model")
        let beforeCancel=completed
        _=app.acceptWords("Tell me a long story about moonlight.",fromEar:false,fast:"")
        app.cancelConversation(notice:false)
        wait(0.45){false}
        check(completed==beforeCancel && !app.pet.busy && !app.talk.active && app.brain.process==nil,"cancel discards any delayed output")
        app.localChatSetting(false,persist:false)
        check(app.localChat.shortHistory.isEmpty && app.brain.history.isEmpty && mind.learner.allowModel && !app.offline && app.full,"previous permission restored with no conversation crossover")
        check(!app.sight.enabled && !app.ear.active && !app.voice.hasPendingSpeech,"no device capture or sound playback")
        print(checks,"checks,",failures,"failures");fflush(stdout)
        return failures==0 ? 0:1
    }
}
