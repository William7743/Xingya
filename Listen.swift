import Cocoa
import AVFoundation

// Audio callbacks never wait for a slow recognizer. Invalidating the ticket on
// stop drops queued old PCM before it can reach the resident recognizer.
private final class PCMSessionGate {
    let slots=DispatchSemaphore(value:64)
    private let lock=NSLock()
    private var ticket:UInt32=0
    func set(_ ticket:UInt32) {lock.lock();self.ticket=ticket;lock.unlock()}
    func matches(_ ticket:UInt32)->Bool {
        lock.lock();defer{lock.unlock()}
        return ticket != 0 && self.ticket==ticket
    }
    func invalidate(_ ticket:UInt32)->Bool {
        lock.lock();defer{lock.unlock()}
        guard self.ticket==ticket else{return false}
        self.ticket=0
        return true
    }
}

final class Listener {
    let worker=DispatchQueue(label:"xingya.pcm",qos:.userInitiated)
    var process:Process?,pipe:Pipe?,engine:AVAudioEngine?
    var active=false,ready=false,ending=false,nonce=0
    private(set) var continuous=false
    private(set) var duplex:DuplexAudioEngine?
    private let pcmGate=PCMSessionGate()
    var continuousState:(String)->Void={_ in}
    var interrupt:()->Void={}
    var onEnergy:(Float)->Void={_ in}
    var ratingTurn:()->Bool={false}
    private var acoustic=AcousticOnset()
    private var audioSession:UInt32=0
    private func noticeOnset(_ data:Data,_ rate:UInt32,_ session:UInt32){
        if audioSession != session {audioSession=session;acoustic=AcousticOnset()}
        let level=acoustic.feed(data,rate:rate)
        if level>0 {
            DispatchQueue.main.async { [weak self] in
                guard let self,self.active,UInt32(truncatingIfNeeded:self.nonce)==session else{return}
                self.onEnergy(level)
            }
        }
    }
    var update:(String)->Void={_ in},partial:(String)->Void={_ in},finished:(String,String,Bool)->Void={_,_,_ in}
    func prepare(){
        guard process==nil else{return}
        let p=Process(),input=Pipe(),output=Pipe()
        p.executableURL=URL(fileURLWithPath:"/Library/Frameworks/Python.framework/Versions/3.11/bin/python3.11")
        p.arguments=["-IBS",resourceURL.deletingLastPathComponent().appendingPathComponent("ASR/listen.py").path]
        p.standardInput=input;p.standardOutput=output;p.standardError=FileHandle.nullDevice
        // A failed recognizer must not kill the host through SIGPIPE.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        do {try p.run()} catch{update("本地识别模块未启动");return}
        process=p;pipe=input
        DispatchQueue.global(qos:.userInitiated).async{
            var buf=Data()
            while true {
                let chunk=output.fileHandleForReading.availableData
                if chunk.isEmpty {break}
                buf.append(chunk)
                while let i=buf.firstIndex(of:10){
                    let line=buf[..<i];buf.removeSubrange(...i)
                    guard let event=try? JSONSerialization.jsonObject(with:line) as? [String:Any] else{continue}
                    DispatchQueue.main.async{
                        guard self.process===p else{return}
                        if event["ready"] != nil {self.ready=true}
                        guard self.active,event["session"] as? Int == self.nonce else{return}
                        if self.continuous {
                            if let state=event["status"] as? String {self.continuousState(state)}
                            if event["interrupt"] as? Bool == true {self.interrupt()}
                        }
                        if let text=event["partial"] as? String {self.partial(text)}
                        if let text=event["final"] as? String {
                            if !self.continuous {self.stop()}
                            self.finished(text,event["fast"] as? String ?? "",event["native_final"] as? Bool == true)
                        }
                    }
                }
            }
            DispatchQueue.main.async{if self.process===p{self.process=nil;self.ready=false;self.stop();self.update("本地识别进程已退出，请重新点击麦克风")}}
        }
    }
    func toggle(){
        if active {
            if continuous {stop();update("连续对话已停止");return}
            guard !ending else{return}
            ending=true
            guard let e=engine,let out=pipe?.fileHandleForWriting else {stop();update("已取消聆听");return}
            let sr=UInt32(e.inputNode.outputFormat(forBus:0).sampleRate)
            releaseMic()
            worker.async {try? out.write(contentsOf:[sr,0].withUnsafeBytes{Data($0)})}
            update("正在校对…")
            return
        }
        prepare()
        guard process != nil else{return}
        active=true;nonce+=1
        let id=nonce
        update("正在打开麦克风…")
        AVCaptureDevice.requestAccess(for:.audio){ok in
            DispatchQueue.main.async{
                guard id==self.nonce && self.active else{return}
                guard ok else{self.stop();self.update("请在系统设置的麦克风权限中允许星芽");return}
                self.capture()
            }
        }
    }
    /// Explicit UI opt-in. The original manual toggle and recognizers remain
    /// resident, and never run a competing second microphone input.
    func startContinuous(){
        if continuous && active {return}
        if active {stop()}
        prepare()
        guard process != nil else{return}
        continuous=true;active=true;nonce+=1
        let id=nonce
        update("正在打开连续麦克风…")
        AVCaptureDevice.requestAccess(for:.audio){ok in
            DispatchQueue.main.async{
                guard self.active,self.continuous,self.nonce==id else{return}
                guard ok else{self.stop();self.update("请在系统设置的麦克风权限中允许星芽");return}
                self.captureContinuous()
            }
        }
    }
    private func captureContinuous(){
        guard let out=pipe?.fileHandleForWriting else{stop();update("识别进程未连接");return}
        let d=DuplexAudioEngine(),session=UInt32(truncatingIfNeeded:nonce),gate=pcmGate,queue=worker
        duplex=d
        gate.set(session)
        queue.async{try? out.write(contentsOf:[UInt32(1),session].withUnsafeBytes{Data($0)})}
        d.onDeviceChange={ [weak self,weak d] in
            guard let self,let d,self.duplex===d else{return}
            self.stop();self.update("音频设备变化 · 连续聆听已停止")
        }
        do {
            let echo=try d.start { [weak self] rate,pcm in
                guard gate.matches(session),pcm.count%4==0 else{return}
                guard gate.slots.wait(timeout:.now()) == .success else {
                    // Never submit a transcript with lost audio/negation.
                    if gate.invalidate(session) {
                        DispatchQueue.main.async {
                            guard let self,self.active,self.continuous,UInt32(truncatingIfNeeded:self.nonce)==session else{return}
                            self.stop();self.update("识别积压 · 连续聆听已停止")
                        }
                    }
                    return
                }
                var packet=[rate,UInt32(pcm.count/4)].withUnsafeBytes{Data($0)}
                packet.append(pcm)
                let bytes=packet
                queue.async {
                    defer{gate.slots.signal()}
                    guard gate.matches(session) else{return}
                    self?.noticeOnset(pcm,rate,session)
                    try? out.write(contentsOf:bytes)
                }
            }
            setPlayback(false,sharedEngine:echo)
            update(echo ? "连续聆听 · 可打断":"连续聆听 · 播放时暂停识别")
        } catch {
            stop();update("无法启动连续麦克风")
        }
    }
    /// Call immediately before each playback segment starts and after the
    /// renderer has actually stopped. Independent fallback playback must
    /// pass sharedEngine=false so its echo cannot be recognized.
    func setPlayback(_ playing:Bool,sharedEngine:Bool=true) {
        guard continuous,active,let out=pipe?.fileHandleForWriting else{return}
        let aec=sharedEngine && duplex?.echoCancellation==true
        let flags:UInt32=(playing ? 1:0)|(aec ? 2:0)
        let session=UInt32(truncatingIfNeeded:nonce),gate=pcmGate
        worker.async {
            guard gate.matches(session) else{return}
            try? out.write(contentsOf:[UInt32(2),flags].withUnsafeBytes{Data($0)})
        }
    }
    func capture(){
        guard let out=pipe?.fileHandleForWriting else{stop();update("识别进程未连接");return}
        let e=AVAudioEngine(),node=e.inputNode,format=node.outputFormat(forBus:0)
        guard format.sampleRate>0,format.channelCount>0,format.commonFormat == .pcmFormatFloat32 else{stop();update("没有可用的麦克风");return}
        engine=e
        let sr=UInt32(format.sampleRate),queue=worker
        let session=UInt32(truncatingIfNeeded:nonce)
        let mode:UInt32=ratingTurn() ? 3:0
        queue.async{try? out.write(contentsOf:[mode,session].withUnsafeBytes{Data($0)})}
        node.installTap(onBus:0,bufferSize:1024,format:format){buffer,_ in
            guard let data=buffer.floatChannelData?[0] else{return}
            let n=Int(buffer.frameLength)
            if n==0 {return}
            var packet=[sr,UInt32(n)].withUnsafeBytes{Data($0)}
            if buffer.stride==1 {packet.append(Data(bytes:data,count:n*4))}
            else {
                let mono=(0..<n).map{data[$0*buffer.stride]}
                mono.withUnsafeBytes {packet.append(contentsOf:$0)}
            }
            let bytes=packet
            queue.async{ [weak self] in
                self?.noticeOnset(Data(bytes.dropFirst(8)),sr,session)
                try? out.write(contentsOf:bytes)
            }
        }
        do{try e.start();update("正在听 · 停顿后结束，再点一次也可结束")}catch{stop();update("无法启动麦克风")}
        let id=nonce
        DispatchQueue.main.asyncAfter(deadline:.now()+17){if self.nonce==id {self.stop();self.update("录音已结束")}}
    }
    func releaseMic(){
        if let e=engine {e.inputNode.removeTap(onBus:0);e.stop();engine=nil}
    }
    func stop(){
        pcmGate.set(0)
        duplex?.stop();duplex=nil
        continuous=false
        releaseMic()
        if active,let out=pipe?.fileHandleForWriting {
            // Drop the last utterance's PCM, including on UI cancellation.
            worker.async{try? out.write(contentsOf:Data(count:8))}
        }
        active=false;ending=false;nonce+=1
    }
    func quit(){stop();if let p=process,p.isRunning {p.terminate()};process=nil}
}
