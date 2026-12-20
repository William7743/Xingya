import Foundation

/// User-facing perception is derived from observed, recent measurements.
/// It is never generated from the general model's idea of what's in a room.
enum SensoryGrounding {
    enum Question {case scene,person,count,gesture,appearance,held,audio}
    static func classify(_ key:DialogueKey)->Question?{
        var s=key.words
        guard s.count<105 else{return nil}
        let barriers=["照片里","截图","这张图","附图","附件","文件","屏幕","电脑上","桌面上","网页","代码","视频中","视频里","副本","你认为","预测","未来","in my photo","in the photo","in this photo","in that photo","in the picture","in this picture","attached","image i sent","in this image","screen","desktop","file","web page","website","source code","video clip","in this video","in the future"]
        guard !barriers.contains(where:s.contains) else{return nil}
        for prefix in ["hey xingya, ","xingya, ","xingya ","please ","星芽，","星芽,","星芽","请你","麻烦你","请"] where s.hasPrefix(prefix) {
            s=String(s.dropFirst(prefix.count)).trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
        }
        if ["听得到吗","听到了吗","听得见吗","你能听见吗","你听得到吗","你能听到吗","你能听到我说话吗","听到我的声音了吗","你听得见我吗","你能听见我的声音吗","你在听吗","can you hear me","can you hear me now","do you hear me","can you hear my voice","are you listening","are you listening to me"].contains(s){return .audio}
        func has(_ list:[String])->Bool{list.contains(where:s.contains)}
        func starts(_ list:[String])->Bool{list.contains(where:s.hasPrefix)}
        let visual=starts(["你看见","你看到","能看到我","你能看见","你能看到","看到我","你看得见","看得到我","看得见我","你看得到","能看见我","你现在看到","你现在能看到","现在能看到","现在看见","现在看到","我在画面","我在镜头","我比的","我比了","我的手势","这是几个手指","我伸了几根手指","猜猜我比","我手里","我拿着","看看我手","看一下我手","我身后","我的身后","我背后","我后面","我旁边","我穿","我的衣服","我的头发","房间里有","描述一下房间","描述我现在","描述你看到","看看我房间","看看你面前","看看镜头","看一下镜头","看下摄像头","摄像头里","镜头里","画面里","what's in my hand","what is in my hand","where am i","can you see","do you see","what do you see","what are you seeing","what am i holding","what can you see","what's in front of you","what is in front of you","what gesture","what is my hand","what am i wearing","what color is my","what colour is my","what's behind me","what is behind me","what's next to me","what's in my room","what is in my room","look through your camera","look through the camera","look at my room","describe the room","describe my room","describe what you see","describe what you can see","how many people","how many faces","how many fingers","am i in view","am i visible"])
        guard visual else{return nil}
        if has(["穿","衣服","肤色","样貌","长什么样","头发","几岁","漂亮","性别","胖吗","wearing","color is my","colour is my","hair color","look like","what age"]){return .appearance}
        if has(["几个人","多少人","几张脸","人数","how many people","how many faces"]){return .count}
        if has(["拿着","手里","手上拿","holding","in my hand"]){return .held}
        if has(["手势","我比的","我比了","我比什","手指","握拳","gesture","my hand","fingers","my fist"]){return .gesture}
        if ["看到我吗","看得到我吗","能看到我吗","你能看到我吗","你能看见我吗","你看到我了吗","看得见我吗","能看见我吗","你看得见我吗","你看得到我吗","你能看到我么","can you see me","can you see me now","do you see me","can you see my face","am i in view","am i visible","where am i"].contains(s) || starts(["我在画面","我在镜头"]){return .person}
        return .scene
    }
    static func answer(_ q:Question,english en:Bool,microphone:Bool,heard:Bool,camera:Bool,sample:VisionSample?,time:Double)->String{
        if q == .audio {
            if heard {return en ? "I'm here. I received your voice.":"我在，刚才这句听到了。"}
            if microphone{return en ? "My microphone is on. Your last message came in as text.":"麦克风已开启，这一句是文字发来的。"}
            return en ? "My microphone is off. I can read your message.":"麦克风还没打开。我能读到你的文字。"
        }
        guard camera else{return en ? "My camera is off. You can turn on Vision in the chat.":"摄像头还没打开。点上方的「开启视觉」，我就能看向你。"}
        guard let s=sample,(0...1.35).contains(time-s.timestamp) else{return en ? "I'm waiting for a clear image.":"我还在等一帧清楚的画面。"}
        if q == .appearance {return en ? "I can't reliably describe what you're wearing or what you look like.":"我还不能可靠辨认穿着或外貌。"}
        if q == .count {
            if s.faceCount>0 {return en ? "I can detect \(s.faceCount) visible \(s.faceCount == 1 ? "face":"faces"). I can't count everyone outside the frame.":"我在画面里检测到 \(s.faceCount) 张脸。实际人数可能更多。"}
            return en ? "I can't make out any faces.":"我暂时没有看清人脸。"
        }
        if q == .gesture {
            if let g=s.handGesture,s.handCount==1,s.handConfidence>0.55 {
                let name=["openPalm":"an open palm","peace":"a V sign","point":"a pointing finger","fist":"a fist"][g.rawValue] ?? "a hand"
                return en ? "It looks like "+name+".":"看起来你在"+g.message+"。"
            }
            return en ? "I can't make out a single clear gesture yet.":"这个手势我还看不清。请只伸出一只手。"
        }
        var parts=[String]()
        if q != .held,let face=s.face,s.faceConfidence>=0.45 {
            let whereAt=face.midX>0.60 ? (en ? "on the left":"左边"):face.midX<0.40 ? (en ? "on the right":"右边"):(en ? "near the center":"中间")
            parts.append(en ? "I see a face "+whereAt+" in the mirrored view.":"镜像画面"+whereAt+"有人。")
        }
        if q == .person {return parts.first ?? (en ? "I can't make out a face just now.":"我现在还没看清人脸。")}
        if q == .held {parts.append(en ? "I can't tell which object is in your hand.":"我还无法判断你具体拿着什么。")}
        if let item=s.sceneLabels.first,let stamp=s.sceneTimestamp,(0...2.8).contains(time-stamp),item.confidence>=0.65,
            VisionSceneClassifier.allowed.values.contains(where:{$0.identifier==item.identifier && $0.label==item.label}) {
            parts.append(en ? "Possible match in the scene — "+item.identifier.replacingOccurrences(of:"_",with:" ")+".":"画面里可能有"+item.label+"。")
        }
        if parts.isEmpty {return en ? "Nothing is clear enough for me to describe yet.":"我暂时没认出能确定的东西。"}
        return parts.joined(separator:en ? " ":"")
    }
}

extension Companion {
    func answerSensoryQuestion(_ raw:String,key:DialogueKey,spoken:Bool)->Bool {
        guard let q=SensoryGrounding.classify(key) else{return false}
        choices.cancel();mind?.dismissInvitation();stopSpeaking()
        userIntent?(raw)
        let answer=SensoryGrounding.answer(q,english:key.english,microphone:ear.active,heard:spoken,camera:sight.active,sample:visionSnapshot,time:Double(now()))
        write(spoken ? "语音":"你",raw);write("星芽",answer)
        if !pet.busy {pet.cortex.engage();pet.bounce();status.stringValue="本机感知";say(answer,monitorTurn:spoken)}
        return true
    }
}
