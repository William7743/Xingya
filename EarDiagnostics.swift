import Cocoa

/// Run with the checked-in, synthetic, bilingual decoder outputs only.
/// Uses a temporary skill library, no microphone, speaker or remote calls.
enum EarDiagnostics {
    static func verify(_ app:Companion)->Int32 {
        let fm=FileManager.default
        let f=URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent("fixtures.json")
        guard let data=try? Data(contentsOf:f),data.count<20000,let lines=try? JSONDecoder().decode([[String]].self,from:data),lines.count>=40 else{
            print("Run from QA/spokenActions with the supplied fixtures.json");return 2
        }
        let suite="local.xingya.ear-test."+UUID().uuidString
        let dir=fm.temporaryDirectory.appendingPathComponent(suite)
        let settings=UserDefaults(suiteName:suite)!
        settings.set(true,forKey:"noCoach");settings.set(true,forKey:"pauseInitiative")
        defer{settings.removePersistentDomain(forName:suite);try? fm.removeItem(at:dir)}
        app.isStartup=true;app.demonstrationFile=dir.appendingPathComponent("demo.json")
        let pet=Pet(testing:true);app.pet=pet;app.makeChat();app.voice.muted=true
        let mind=AutonomousMind(app,store:dir.appendingPathComponent("learning.json"),settings:settings)
        app.mind=mind
        var tests=0,errors=0
        func check(_ good:Bool,_ reason:String){
            tests+=1;errors+=good ? 0:1
            print(good ? "PASS":"FAIL",reason)
        }
        let names=["zh_name":"星斩","zh_play":"星斩","zh_name_other":"银河步","zh_play_other":"银河步","en_name":"Silver Arc","en_play":"Silver Arc"]
        for row in lines where row.count==3 {
            let id=row[0],final=row[1],fast=row[2]
            let label=id+"  "+final+"  /  "+fast
            pet.halt();app.context.reset();app.lastCommandAt = -100
            if id.hasSuffix("stop_ear") {
                check(DialogueKey(final).endsListening,label);continue
            }
            if id.hasSuffix("stop_talk"){
                check(DialogueKey(final).stopVoice,label);continue
            }
            if id.contains("_name") {
                _=app.acceptMotion(id=="zh_name" ? "@motion slash 0 4.5 1 1":id=="zh_name_other" ? "@motion grin 0 2 0.7 0":"@motion tilt 0 2 0.64 0")
                pet.halt()
            }
            if id.hasSuffix("_stop"){_=app.acceptMotion("@motion yaw 0 2 0.6 0")}
            let count=app.transcript.string.count
            let received=app.acceptWords(final,fromEar:true,fast:fast)
            let line=String(app.transcript.string.dropFirst(count))
            if let name=names[id] {
                let entry=app.repertoire.find(name)
                check(received && entry != nil && (id.contains("_name") || (app.context.lastProgram==entry?.program && pet.live != nil)),label);continue
            }
            if id.contains("_no_sword") || id.contains("tail_veto") || id.contains("noise_only") || id.contains("cache_more") {
                check(pet.live==nil,label);continue
            }
            if id.contains("_hello") || id.hasSuffix("_thought") {
                check(received && pet.live==nil && line.contains("星芽"),label);continue
            }
            if id.hasSuffix("_stop") {check(received && pet.live==nil,label);continue}
            if id.hasPrefix("barge_") {
                check(!received && pet.live==nil,"legacy corrupted barge-in rejected without motion");continue
            }
            let actual=Set(pet.live?.tracks.map{$0.key} ?? [])
            let expected=id.contains("_drawslash") ? "slash":id.contains("leftforehead") ? "ltoforehead":id.contains("rightforehead") ? "rtoforehead":id.contains("wave") ? "wave":"recline"
            var matched=actual.contains(expected) || (expected=="wave" && actual.contains(where:{$0.hasSuffix("wave")}))
            if id.hasSuffix("_lie") || id.hasSuffix("_rise") {
                let amount=pet.live?.tracks.first(where:{$0.key=="recline"})?.a ?? 0
                matched = matched && (id.hasSuffix("_rise") ? amount<0:amount>0)
            }
            check(received && matched,label+" → "+actual.sorted().joined(separator:","))
        }
        pet.halt()
        _=app.repertoire.add(NamedMovement(name:"银河布",program:"@motion curl 0 1.5 1 0",demonstration:nil))
        _=app.repertoire.add(NamedMovement(name:"Silver Ark",program:"@motion curl 0 1.5 1 0",demonstration:nil))
        for pair in [("做一遍银河步","做一遍银河布"),("做一遍银河步",""),("play my move silver ark","play my move silver arc"),("play my move Silver Arc","do not play my move Silver Arc"),("做一遍星斩","不要做一遍星斩"),("做一遍星斩？",""),("别拔剑","白剑挥砍"),("白剑挥看","不要白剑"),("le down","don't lie down"),("左手摸个头","右手摸额头"),("touch your forhed with your left hand","touch your forehead with your right hand"),("烫下","关掉摄像头"),("Xingya, what does lie down mean?","lie down"),("我刚才说的是躺下","躺下")] {
            pet.halt();app.context.reset()
            _=app.acceptWords(pair.0,fromEar:true,fast:pair.1)
            check(pet.live==nil,"no false motion for "+pair.0+" / "+pair.1)
        }
        func heard(_ a:String,_ b:String){_=app.acceptWords(a,fromEar:true,fast:b)}
        pet.halt();app.context.reset();app.choices.cancel()
        heard("请用手摸鼻尖","请用左手摸鼻尖")
        check(app.choices.waiting && pet.live==nil,"missing side elicits clarification")
        heard("对","对")
        check(app.choices.waiting && pet.live==nil,"yes cannot choose a side")
        heard("左手","左手")
        check(!app.choices.active && pet.live?.tracks.contains(where:{$0.key=="ltonose"})==true,"agreed side resolves clarification")
        pet.halt();app.context.reset()
        heard("惊讶用左手摸鼻剑","惊讶用左手摸鼻")
        check(app.choices.waiting && pet.live==nil,"unseen dual ASR suggestion from simulated speech")
        heard("对","不是")
        check(!app.choices.active && pet.live==nil,"one negative hypothesis cancels confirmation")
        heard("PLEASE DRAW YOUR SORD AND SLASH THREE TIMES","PLEASE DRAW YOUR SWORD AND SLASH THREE TIMES")
        check(app.choices.waiting && pet.live==nil,"English homophone waits for consent")
        heard("yes","yes")
        check(!app.choices.active && pet.live?.tracks.contains(where:{$0.key=="slash"})==true,"voice confirmation commits only the displayed motion")
        pet.halt();app.context.reset()
        for pair in [("拔剑挥砍两次","拔剑挥砍三次"),("jump twice","jump three times"),("挥手两次","挥手"),("walk two steps to the left","walk three steps to the left")] {
            heard(pair.0,pair.1)
            check(!app.choices.active && pet.live==nil && app.blockMotion==false,"disagreed count stays local "+pair.0)
        }
        heard("星芽请收件","星芽请收件")
        check(pet.live==nil,"ambiguous homophone never directly commits")
        // Real synthetic PCM outputs from QA/earTiming.
        for pair in [("向左走让步","向左走两步","向左走两步"),
                     ("向右走让步","向右走两步","向右走两步")] {
            pet.halt();app.context.reset();app.choices.cancel();app.lastCommandAt = -100
            heard(pair.0,pair.1)
            check(pet.live != nil && app.context.lastProgram==Cue(pair.2)?.code,"paired walking homophone "+pair.0+" / "+pair.1)
        }
        for pair in [
            ("TOUCH YOUR FORHEAD WITH YOU RIGHT HAND KNOW YOUR LEFHT HAND","TOUCH YOUR FOREHEAD WITH YOUR RIGHT HAND KNOW YOUR LEFT HAND"),
            ("touch your forehead with your left hand know your right hand","touch your forehead with your left hand know your right hand"),
            ("touch your forehead with your right hand no your left hand","touch your forehead with your right hand no your left hand"),
            ("右手摸额头不用左手","右手摸额头不用左手"),
            ("白剑挥看不要白剑","白剑挥砍不要拔剑"),
            ("DRAY YOUR SWORD AND SLASH DO NOT DRAY YOUR SWORD","DRAW YOUR SWORD AND SLASH DO NOT DRAW YOUR SWORD"),
            ("向左走让步","向右走两步"),
            ("向左走让步","向左走三步"),
            ("不要向左走让步","向左走两步"),
            ("向左走让步吗","向左走两步"),
            ("向左走让步",""),
            ("我刚才在想今天要不要出去走走","我刚才在想今天要不要出去走走"),
            ("I THINK WE SHOULD TALK ABOUT SOMETHING ELSE","I THINK WE SHOULD TALK ABOUT SOMETHING ELSE")
        ] {
            pet.halt();app.context.reset();app.choices.cancel();app.lastCommandAt = -100
            heard(pair.0,pair.1)
            check(pet.live==nil,"earTiming no unintended motion "+pair.0+" / "+pair.1)
        }
        check(SpokenGrammar.blocksConversation("touch your forehead with your right hand know your left hand") &&
              !SpokenGrammar.blocksConversation("I know the answer") &&
              !SpokenGrammar.blocksConversation("touch your forehead with your right hand"),
              "spoken correction guard is limited to opposite explicit hands")
        app.choices.cancel()
        mind.learner.cancel();mind.learner.flush()
        check(!app.sight.enabled && !app.ear.active && !app.voice.hasPendingSpeech && !app.talk.active && app.brain.process==nil,"no sensors, remote dialogue or audio output")
        print(tests,"checks,",errors,"failures");fflush(stdout)
        return errors==0 ? 0:1
    }
}
