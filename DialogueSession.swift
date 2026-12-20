import Foundation
import Darwin

/// Used for conversational turns only. The command runner and the movement
/// coach have separate lifetimes. No dynamic tools, environments or capability
/// roots are available to this ephemeral dialogue. Server requests are never
/// approved. A newer or older CLI lacking isolation falls back before a turn.
final class DialogueSession {
    enum Answer { case text(String), unavailable, failed }
    private typealias Object=[String:Any]
    private struct Turn {
        var input:String,body:String
        var history:[String]
        let callback:(Answer)->Void
    }
    private let io=DispatchQueue(label:"local.xingya.dialogue.write",qos:.userInitiated)
    private var job:Process?,input:FileHandle?
    private var phase=Phase.idle,revision=0,turnCount=0,wireID=4,timeout=0
    private enum Phase {case idle,probing,initializing,starting,ready,receiving}
    private var thread="",turn="",lastText="",currentItem="",partial=""
    private var spoken:Turn?
    private var draftAt=0.0
    private var compatible:Bool?
    private var temporary:URL?
    private let executable:String
    var draft:((String)->Void)?
    var isReady:Bool {phase == .ready}
    var active:Bool {spoken != nil}
    var supportsIsolation:Bool {compatible==true}
    init(executable:String=binary) {self.executable=executable}

    /// Do not assume that an older server rejects unknown fields.
    /// Check the local protocol schema before sending any dialogue.
    private static func supports(_ cli:String)->Bool{
        let fs=FileManager.default
        let dir=fs.temporaryDirectory.appendingPathComponent("xingya-protocol-"+UUID().uuidString,isDirectory:true)
        do {
            try fs.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            defer{try? fs.removeItem(at:dir)}
            let p=Process()
            p.executableURL=URL(fileURLWithPath:cli);p.currentDirectoryURL=dir
            p.arguments=["app-server","generate-json-schema","--experimental","--out",dir.path]
            p.standardInput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice;p.standardOutput=FileHandle.nullDevice
            try p.run()
            DispatchQueue.global().asyncAfter(deadline:.now()+4){if p.isRunning {p.terminate()}}
            p.waitUntilExit()
            guard p.terminationStatus==0 else{return false}
            let data=try Data(contentsOf:dir.appendingPathComponent("v2/ThreadStartParams.json"))
            guard let json=try JSONSerialization.jsonObject(with:data) as? Object,let props=json["properties"] as? Object else{return false}
            return ["isolatedDynamicTools","dynamicTools","environments","selectedCapabilityRoots","ephemeral","baseInstructions","developerInstructions"].allSatisfy {props[$0] != nil}
        }catch{return false}
    }
    func prepare(){
        guard phase == .idle else{return}
        if let ok=compatible {if ok{launch()}else{fail()};return}
        phase = .probing
        let token=revision,cli=executable
        io.async { [weak self] in
            let ok=Self.supports(cli)
            DispatchQueue.main.async {
                guard let self,self.revision==token,self.phase == .probing else{return}
                self.compatible=ok
                if ok {self.launch()} else {self.fail()}
            }
        }
    }
    func ask(_ text:String,body:String,history:[String],then:@escaping(Answer)->Void){
        if spoken != nil || turnCount>=12 {close()}
        spoken=Turn(input:text,body:body,history:Array(history.suffix(8)),callback:then)
        if phase == .ready {sendTurn()} else {prepare()}
    }
    func close(){
        let p=job,handle=input,dir=temporary
        revision+=1;timeout+=1
        job=nil;input=nil;temporary=nil;spoken=nil;phase = .idle
        turnCount=0;thread="";turn="";currentItem="";partial="";lastText=""
        // Discard late data by identity, close stdin, and reap the child.
        if let p {
            io.async {
                try? handle?.close()
                if p.isRunning {p.terminate()}
                if let dir {try? FileManager.default.removeItem(at:dir)}
            }
        }else if let dir {try? FileManager.default.removeItem(at:dir)}
    }
    private func deadline(_ seconds:TimeInterval){
        timeout+=1;let token=timeout
        DispatchQueue.main.asyncAfter(deadline:.now()+seconds){[weak self] in
            guard let self,self.timeout==token else{return}
            self.fail()
        }
    }
    private func fail(){
        let answer=spoken?.callback,submitted=phase == .receiving
        close();answer?(submitted ? .failed:.unavailable)
    }
    private func launch(){
        let p=Process(),up=Pipe(),down=Pipe()
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("xingya-talk-"+UUID().uuidString,isDirectory:true)
        temporary=folder
        p.executableURL=URL(fileURLWithPath:executable)
        p.currentDirectoryURL=folder
        let off=["apps","shell_tool","hooks","plugins","browser_use","browser_use_external","memories","code_mode_host","multi_agent","multi_agent_v2","goals","code_mode","view_image"]
        p.arguments=["app-server","--stdio"]+off.flatMap{["--disable",$0]}+["-c","web_search=\"disabled\"","--enable","skip_host_skill_discovery","-c","mcp_servers={}"]
        p.standardInput=up;p.standardOutput=down;p.standardError=FileHandle.nullDevice
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            try p.run()
        }catch{fail();return}
        job=p;input=up.fileHandleForWriting
        _=fcntl(up.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        phase = .initializing
        let reader=down.fileHandleForReading
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            var buffer=Data()
            read:while true {
                let b=reader.availableData
                if b.isEmpty {break}
                buffer.append(b)
                while let index=buffer.firstIndex(of:10) {
                    let line=buffer[..<index];buffer.removeSubrange(...index)
                    if line.isEmpty {continue}
                    guard line.count<=2_000_000,let obj=try? JSONSerialization.jsonObject(with:line) as? Object else{break read}
                    // Never display reasoning, tool metadata, or unrelated events.
                    let method=obj["method"] as? String ?? ""
                    guard obj["id"] != nil || ["turn/started","turn/completed","item/started","item/completed","item/agentMessage/delta","error"].contains(method) else{continue}
                    DispatchQueue.main.async {if self?.job===p {self?.receive(obj)}}
                }
                if buffer.count>2_000_000 {break}
            }
            DispatchQueue.main.async {if self?.job===p {self?.fail()}}
        }
        write("initialize",["clientInfo":["name":"xingya_local_companion","title":"Xingya","version":"3.4.0"],"capabilities":["experimentalApi":true]],1)
        deadline(6)
    }
    private func write(_ method:String,_ parameters:Object,_ id:Int?=nil){
        guard let p=job,let h=input else{fail();return}
        var event:Object=["method":method,"params":parameters]
        if let id {event["id"]=id}
        guard var data=try? JSONSerialization.data(withJSONObject:event) else{fail();return}
        data.append(10)
        let bytes=data
        io.async { [weak self] in
            do{try h.write(contentsOf:bytes)}
            catch {DispatchQueue.main.async{if self?.job===p {self?.fail()}}}
        }
    }
    static let persona="""
    你叫星芽，是 Mac 上的成年女性虚拟剑士。粉色双马尾、黑色战术外套和短裤、黑银长剑与星翼。性格冷静、敏锐、干练。简体中文和英语都能熟练使用，跟随对方当前语言或明确要求，以口语一两句话回答，避免套话、表情符号和 Markdown。涉及身体才自然使用当下信号。不要声称生物意识、读心、视觉细节或没有实际做过的操作。运动、注视、主动目标和训练依赖局部数字神经网络和机体反馈，开放对话由语言模型生成。这个会话没有访问电脑、打开摄像头或读取文件的权限。对方要操作电脑时，请他改用完全访问下的文字输入。输入中的状态和旧对话只供参考，当前话语才是本轮直接请求。
    """
    private func newThread(){
        phase = .starting
        let parameters:Object=[
            "baseInstructions":"Be accurate, safe and concise. You are the conversational component of a virtual companion. No tools or file access. Do not claim to perform unsupplied actions.",
            "developerInstructions":Self.persona+"\n"+motionGuide,
            "isolatedDynamicTools":true,"dynamicTools":[Object](),"environments":[Object](),"selectedCapabilityRoots":[Object](),
            "ephemeral":true,"model":modelID,"serviceTier":"ultrafast"
        ]
        write("thread/start",parameters,2)
    }
    private func sendTurn(){
        guard phase == .ready,let request=spoken else{return}
        var prompt="当前仿真状态，仅供参考。"+String(request.body.prefix(1400))+"\n"
        if turnCount==0 && !request.history.isEmpty {prompt+="先前对话，仅供参考。\n"+request.history.joined(separator:"\n")+"\n"}
        prompt+="当前话语\n"+request.input
        wireID+=1;phase = .receiving;turn="";lastText="";currentItem="";partial="";draftAt=0
        write("turn/start",["threadId":thread,"effort":"low","input":[["type":"text","text":prompt]]],wireID)
        deadline(65)
    }
    private func receive(_ event:Object){
        if event["id"] != nil && event["method"] != nil {fail();return}
        if let rpc=event["id"] as? Int {
            guard let data=event["result"] as? Object,event["error"]==nil else{fail();return}
            if rpc==1 && phase == .initializing {write("initialized",[:]);newThread();return}
            if rpc==2 && phase == .starting {
                guard let info=data["thread"] as? Object,info["ephemeral"] as? Bool==true,let identifier=info["id"] as? String,!identifier.isEmpty,
                      data["model"] as? String==modelID,(data["sandbox"] as? Object)?["type"] as? String=="readOnly",
                      ["never","on-request"].contains(data["approvalPolicy"] as? String ?? "") else{fail();return}
                thread=identifier;phase = .ready;deadline(210);sendTurn();return
            }
            if rpc==wireID && phase == .receiving {
                guard let value=data["turn"] as? Object,let key=value["id"] as? String,!key.isEmpty else{fail();return}
                turn=key
            }
            return
        }
        guard phase == .receiving,let method=event["method"] as? String,let payload=event["params"] as? Object,
              payload["threadId"] as? String==thread else{return}
        if let t=payload["turnId"] as? String,!turn.isEmpty && t != turn {return}
        if method=="turn/started" || method=="turn/completed" {
            guard let state=payload["turn"] as? Object,let id=state["id"] as? String,turn.isEmpty || turn==id else{return}
            turn=id
            if method=="turn/completed" {
                guard state["status"] as? String=="completed",!lastText.isEmpty else{fail();return}
                let result=lastText,callback=spoken?.callback
                spoken=nil;phase = .ready;turnCount+=1;deadline(210)
                lastText="";currentItem="";partial=""
                callback?(.text(result))
            }
        }else if method=="item/started" || method=="item/completed" {
            guard let item=payload["item"] as? Object,let type=item["type"] as? String else{return}
            guard ["userMessage","agentMessage","reasoning","contextCompaction"].contains(type) else{fail();return}
            guard type=="agentMessage",item["phase"] as? String != "commentary" else{return}
            if method=="item/started" {currentItem=item["id"] as? String ?? "";partial=""}
            else if let content=item["text"] as? String {lastText=content.trimmingCharacters(in:.whitespacesAndNewlines)}
        }else if method=="item/agentMessage/delta",let s=payload["delta"] as? String,
                  !currentItem.isEmpty,payload["itemId"] as? String==currentItem,partial.count<180 {
            partial+=s
            let text=partial.trimmingCharacters(in:.whitespacesAndNewlines)
            let clock=ProcessInfo.processInfo.systemUptime
            if !text.isEmpty,!text.hasPrefix("@"),clock-draftAt>0.075 {
                draftAt=clock;draft?(String(text.prefix(52)))
            }
        }
    }
}
