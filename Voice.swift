import Cocoa
import AVFoundation

/// Amplitude of the exact Kokoro WAV being played, sampled every 10 ms.
/// Prepared on the synthesis reader queue. No timer, audio tap or extra output.
struct SpeechEnvelope {
    private let levels:[Float]
    init(_ wav:Data) {
        // Voice/speak.py emits canonical mono 24 kHz, 16-bit little-endian WAV.
        // Leave the mouth closed on other formats, without affecting playback.
        var energy:[Float]=wav.withUnsafeBytes { (bytes:UnsafeRawBufferPointer) in
            func word(_ offset:Int) -> UInt32 {
                UInt32(littleEndian:bytes.loadUnaligned(fromByteOffset:offset,as:UInt32.self))
            }
            guard bytes.count>44,bytes.count%2==0,
                  word(0)==0x46464952,word(8)==0x45564157,word(12)==0x20746D66,
                  word(16)==16,word(20)==0x00010001,word(24)==24000,
                  word(32)==0x00100002,word(36)==0x61746164,
                  Int(word(40))==bytes.count-44 else{return []}
            var result=[Float]()
            result.reserveCapacity((bytes.count-44)/480+1)
            for start in stride(from:44,to:bytes.count,by:480) {
                let end=min(start+480,bytes.count)
                var sum:Float=0
                for i in stride(from:start,to:end,by:2) {
                    let x=Float(Int16(littleEndian:bytes.loadUnaligned(fromByteOffset:i,as:Int16.self)))/32768
                    sum+=x*x
                }
                result.append(10*log10(max(1e-9,sum/Float((end-start)/2))))
            }
            return result
        }
        guard !energy.isEmpty else {levels=[];return}
        // The English voice is quieter. Limit per-phrase gain so silence or
        // isolated low-level background noise can never become a loud vowel.
        let peak=min(-10,max(-19,energy.sorted()[energy.count*95/100]))
        var value:Float=0
        for i in energy.indices {
            let target=min(1,max(0,1+(energy[i]-peak)/25))
            // Exponential attack ~15 ms, release ~28 ms, then close completely.
            value+=(target-value)*(target>value ? 0.49:0.30)
            energy[i]=value<0.035 ? 0:value
        }
        levels=energy
    }
    func at(_ time:TimeInterval)->Float {
        let position=time*100
        guard position>=0,position<Double(levels.count) else{return 0}
        let i=Int(position),a=levels[i],b=i+1<levels.count ? levels[i+1]:0
        return a+(b-a)*Float(position-Double(i))
    }
}

final class LocalVoice:NSObject,AVAudioPlayerDelegate {
    var isSpeaking:Bool {player?.isPlaying == true || duplexPlayer?.isPlaying==true}
    var hasPendingSpeech:Bool {isSpeaking || rapidSpeech?.pending==true || workerBusy || cachePending || !chunks.isEmpty}
    /// Main app supplies the active continuous listener's duplex engine.
    /// A nil route preserves the original AVAudioPlayer manual mode.
    var duplexRoute:()->DuplexAudioEngine?={nil}
    /// Called before playback and when it ends. The second flag identifies the
    /// shared engine route, allowing the listener to mute independent output.
    var playbackChanged:(Bool,Bool)->Void={_,_ in}
    private var speechTime:TimeInterval? {
        guard !muted else{return nil}
        if let duplexPlayer,duplexPlayer.isPlaying {return duplexPlayer.playbackTime}
        guard let player,player.isPlaying else{return nil}
        return player.currentTime
    }
    var speechPose:SpeechPose {
        guard let time=speechTime,let envelope else{return SpeechPose()}
        let amplitude=envelope.at(time)
        return motion?.at(time,amplitude:amplitude) ?? SpeechPose(jaw:amplitude*0.64)
    }
    var mouth:Float {
        guard let time=speechTime,let envelope else{return 0}
        return envelope.at(time)
    }
    var muted=UserDefaults.standard.bool(forKey:"voiceMuted")
    var onError:(()->Void)?
    private var proc:Process?
    private var player:AVAudioPlayer? {didSet {if player==nil {envelope=nil;motion=nil}}}
    private weak var duplexPlayer:DuplexAudioEngine?
    private var envelope:SpeechEnvelope?
    private var motion:SpeechMotion?
    private var chunks=[(Data,SpeechEnvelope,SpeechMotion?)]()
    private var generation=0
    /// Load the local model without playing or capturing anything. Invoke when
    /// continuous conversation starts; manual speech starts it lazily as well.
    private var rapidSpeech:RapidSpeech?
    private(set) var rapid=UserDefaults.standard.bool(forKey:"useRapidVoice")
    func chooseRapid(_ enabled:Bool){
        guard enabled != rapid else{prepare();return}
        stop();rapid=enabled
        UserDefaults.standard.set(enabled,forKey:"useRapidVoice")
        if enabled {resetWorker()}else{rapidSpeech=nil}
        prepare()
    }
    private func fastVoice()->RapidSpeech{
        if let r=rapidSpeech {return r}
        let r=RapidSpeech();rapidSpeech=r;return r
    }
    func prepare(){
        guard !muted else{return}
        if rapid {fastVoice().prepare()}
        else {SpeechCache.shared.warmGreetings();_=ensureWorker()}
    }
    func shutdown(){stop();resetWorker()}
    private var workerInput:FileHandle?
    private var workerBusy=false
    private var cachePending=false
    private var workerRequest:Int?
    private(set) var workerReady=false
    private func resetWorker(){
        let p=proc,handle=workerInput
        proc=nil;workerInput=nil;workerBusy=false;workerRequest=nil;workerReady=false
        try? handle?.close()
        if let p,p.isRunning {p.terminate()}
    }
    func stop(){
        generation+=1;cachePending=false;rapidSpeech?.cancel()
        let shared=duplexPlayer != nil,hadPlayback=shared || player != nil
        duplexPlayer?.stopPlayback();duplexPlayer=nil
        player?.stop();player=nil;envelope=nil;motion=nil;chunks.removeAll()
        if hadPlayback {playbackChanged(false,shared)}
        // Keep an idle synthesizer warm. An in-flight inference is killed on
        // interruption so new speech never queues behind the cancelled text.
        if workerBusy {resetWorker()}
    }
    @discardableResult private func ensureWorker()->Bool {
        if let proc,proc.isRunning,workerInput != nil {return true}
        resetWorker()
        let p=Process(),output=Pipe(),input=Pipe()
        p.executableURL=URL(fileURLWithPath:"/Library/Frameworks/Python.framework/Versions/3.11/bin/python3.11")
        p.arguments=["-IBS",resourceURL.deletingLastPathComponent().appendingPathComponent("Voice/speak.py").path,"--server"]
        p.standardOutput=output;p.standardInput=input;p.standardError=FileHandle.nullDevice
        p.environment=["PATH":"/usr/bin:/bin","HOME":NSHomeDirectory(),"TMPDIR":NSTemporaryDirectory(),"LANG":"en_US.UTF-8"]
        do {try p.run()}catch{onError?();return false}
        proc=p;workerInput=input.fileHandleForWriting
        DispatchQueue.global(qos:.userInitiated).async{
            let handle=output.fileHandleForReading
            func readExactly(_ count:Int)->Data {
                var result=Data()
                while result.count<count {
                    let part=handle.readData(ofLength:count-result.count)
                    if part.isEmpty {break};result.append(part)
                }
                return result
            }
            while true {
                let header=readExactly(4)
                if header.count != 4 {break}
                let n=header.reduce(0){$0*256+Int($1)}
                guard n>=4,n<16000000 else{break}
                let bytes=readExactly(n)
                guard bytes.count==n else{break}
                if bytes.starts(with:Data("CTL1".utf8)) {
                    guard let control=(try? JSONSerialization.jsonObject(with:bytes.dropFirst(4))) as? [String:Any],
                          let kind=control["kind"] as? String else{break}
                    let id=control["id"] as? Int,ok=control["ok"] as? Bool ?? false
                    DispatchQueue.main.async {
                        guard self.proc===p else{return}
                        if kind=="ready" {self.workerReady=true}
                        if kind=="done",id==self.workerRequest {
                            self.workerBusy=false;self.workerRequest=nil
                            if !ok {self.onError?()}
                        }
                    }
                    continue
                }
                guard let packet=SpeechPacket(bytes),let id=packet.requestID else{break}
                let shape=SpeechEnvelope(packet.wav)
                DispatchQueue.main.async {
                    guard self.proc===p,id==self.generation else{return}
                    self.chunks.append((packet.wav,shape,packet.motion));self.next()
                }
            }
            try? handle.close();p.waitUntilExit()
            DispatchQueue.main.async {
                guard self.proc===p else{return}
                let failed=self.workerBusy
                self.resetWorker()
                if failed {self.onError?()}
            }
        }
        return true
    }
    func speak(_ string:String){
        stop()
        guard !muted,!string.isEmpty else{return}
        let ticket=generation
        if rapid {
            fastVoice().generate(string,clip:{[weak self] wav,shape,_ in
                guard let self,self.generation==ticket,!self.muted else{return}
                self.chunks.append((wav,shape,nil));self.next()
            },failed:{[weak self] tail in
                guard let self,self.generation==ticket,!self.muted else{return}
                self.synthesize(tail,ticket:ticket)
            })
            return
        }
        cachePending=true
        if SpeechCache.shared.load(string,completion:{[weak self] cached in
            guard let self,self.generation==ticket else{return}
            self.cachePending=false
            guard !self.muted else{return}
            if let cached {
                self.chunks.append((cached.wav,cached.envelope,cached.motion));self.next()
            }else{self.synthesize(string,ticket:ticket)}
        }) {return}
        cachePending=false;synthesize(string,ticket:ticket)
    }
    private func synthesize(_ string:String,ticket:Int){
        guard generation==ticket,!muted,ensureWorker(),let input=workerInput else{return}
        workerBusy=true;workerRequest=ticket
        var request=try! JSONSerialization.data(withJSONObject:["id":ticket,"text":string] as [String:Any])
        request.append(10)
        DispatchQueue.global(qos:.userInitiated).async {
            do {try input.write(contentsOf:request)}catch {
                DispatchQueue.main.async {
                    guard self.generation==ticket else{return}
                    self.resetWorker();self.onError?()
                }
            }
        }
    }
    func next(){
        guard player==nil,duplexPlayer==nil,!chunks.isEmpty else{return}
        let (bytes,shape,timeline)=chunks.removeFirst()
        if let route=duplexRoute(),route.isRunning {
            duplexPlayer=route;envelope=shape;motion=timeline
            let ticket=generation
            playbackChanged(true,true)
            if route.play(wav:bytes,completion:{[weak self,weak route] success in
                guard let self,let route,self.generation==ticket,self.duplexPlayer===route else{return}
                self.duplexPlayer=nil;self.envelope=nil;self.motion=nil
                if self.chunks.isEmpty {self.playbackChanged(false,true)}
                if !success {self.onError?()}
                self.next()
            }) {return}
            duplexPlayer=nil;envelope=nil;motion=nil
        }
        do {
            let a=try AVAudioPlayer(data:bytes);player=a;envelope=shape;motion=timeline;a.delegate=self
            playbackChanged(true,false)
            if !a.play(){player=nil;playbackChanged(false,false);onError?()}
        }catch{player=nil;playbackChanged(false,false);onError?()}
    }
    func audioPlayerDidFinishPlaying(_ p:AVAudioPlayer,successfully flag:Bool){
        if player===p {
            player=nil
            if chunks.isEmpty {playbackChanged(false,false)}
            next()
        }
    }
}
