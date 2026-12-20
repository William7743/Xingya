import AVFoundation
import Foundation

/// Own this only while the user explicitly enables continuous conversation.
/// The recognizer's worker owns the delivered PCM; no audio files are created.
final class DuplexAudioEngine {
    private var engine:AVAudioEngine?
    private var player:AVAudioPlayerNode?
    private var installedTap=false
    private var deviceObserver:NSObjectProtocol?
    private var ticket=0
    private var duration:TimeInterval=0
    private let renderFormat=AVAudioFormat(standardFormatWithSampleRate:24000,channels:1)!
    private(set) var echoCancellation=false
    var onDeviceChange:(()->Void)?
    var isRunning:Bool {engine?.isRunning==true}
    var isPlaying:Bool {player?.isPlaying==true}
    var playbackTime:TimeInterval {
        guard let player,player.isPlaying,let render=player.lastRenderTime,
              let time=player.playerTime(forNodeTime:render),time.sampleRate>0 else{return 0}
        return min(duration,max(0,Double(time.sampleTime)/time.sampleRate))
    }
    enum Failure:Error {case noInput,invalidFormat,invalidWave}

    /// Call on the main thread after the usual microphone permission grant.
    /// The bool tells the host whether full-duplex barge-in may be enabled.
    /// On unsupported hardware a fresh engine provides a half-duplex fallback.
    @discardableResult
    func start(_ pcm:@escaping(UInt32,Data)->Void)throws->Bool {
        stop()
        var e=AVAudioEngine()
        guard e.inputNode.inputFormat(forBus:0).sampleRate>0,
              e.inputNode.inputFormat(forBus:0).channelCount>0 else{throw Failure.noInput}
        do {
            try e.inputNode.setVoiceProcessingEnabled(true)
            echoCancellation=e.inputNode.isVoiceProcessingEnabled && e.outputNode.isVoiceProcessingEnabled
        } catch {
            e=AVAudioEngine()
            echoCancellation=false
        }
        let node=e.inputNode
        let format=node.outputFormat(forBus:0)
        guard format.sampleRate>=8000,format.sampleRate<=192000,format.channelCount>0,
              format.commonFormat == .pcmFormatFloat32 else{throw Failure.invalidFormat}
        let p=AVAudioPlayerNode()
        e.attach(p)
        e.connect(p,to:e.mainMixerNode,format:renderFormat)
        let sr=UInt32(format.sampleRate)
        node.installTap(onBus:0,bufferSize:1024,format:format){ buffer,_ in
            guard let samples=buffer.floatChannelData?[0] else{return}
            let count=Int(buffer.frameLength)
            guard count>0 else{return}
            if buffer.stride==1 {pcm(sr,Data(bytes:samples,count:count*MemoryLayout<Float>.size))}
            else {
                let mono=(0..<count).map{samples[$0*buffer.stride]}
                mono.withUnsafeBytes{pcm(sr,Data($0))}
            }
        }
        engine=e;player=p;installedTap=true
        do {try e.start()}catch {stop();throw error}
        deviceObserver=NotificationCenter.default.addObserver(forName:.AVAudioEngineConfigurationChange,object:e,queue:.main){[weak self,weak e] _ in
            guard let self,let e,self.engine===e else{return}
            self.stop()
            self.onDeviceChange?()
        }
        return echoCancellation
    }

    /// Canonical Kokoro PCM WAV, held entirely in memory.
    /// Completion runs on main after the last sample has played.
    @discardableResult
    func play(wav:Data,completion:@escaping(Bool)->Void)->Bool {
        guard let player,isRunning,let buffer=decode(wav) else{return false}
        stopPlayback()
        let generation=ticket
        duration=Double(buffer.frameLength)/24000
        player.scheduleBuffer(buffer,completionCallbackType:.dataPlayedBack){[weak self,weak player] _ in
            DispatchQueue.main.async {
                guard let self,let player,self.player===player,self.ticket==generation else{return}
                player.stop()
                completion(true)
            }
        }
        player.play()
        return true
    }
    private func decode(_ wav:Data)->AVAudioPCMBuffer? {
        wav.withUnsafeBytes { (bytes:UnsafeRawBufferPointer) -> AVAudioPCMBuffer? in
            func word(_ offset:Int)->UInt32 {UInt32(littleEndian:bytes.loadUnaligned(fromByteOffset:offset,as:UInt32.self))}
            guard bytes.count>44,bytes.count%2==0,word(0)==0x46464952,word(8)==0x45564157,
                  word(12)==0x20746D66,word(16)==16,word(20)==0x00010001,
                  word(24)==24000,word(32)==0x00100002,word(36)==0x61746164,
                  Int(word(40))==bytes.count-44 else{return nil}
            let count=(bytes.count-44)/2
            guard let buffer=AVAudioPCMBuffer(pcmFormat:renderFormat,frameCapacity:AVAudioFrameCount(count)),
                  let floats=buffer.floatChannelData?[0] else{return nil}
            buffer.frameLength=AVAudioFrameCount(count)
            for i in 0..<count {
                floats[i]=Float(Int16(littleEndian:bytes.loadUnaligned(fromByteOffset:44+i*2,as:Int16.self)))/32768
            }
            return buffer
        }
    }
    func stopPlayback() {
        ticket+=1;duration=0;player?.stop()
    }
    func stop() {
        if let observer=deviceObserver{NotificationCenter.default.removeObserver(observer);deviceObserver=nil}
        stopPlayback()
        if let engine {
            if installedTap {engine.inputNode.removeTap(onBus:0)}
            engine.stop()
        }
        installedTap=false;engine=nil;player=nil;echoCancellation=false
    }
    deinit {stop()}
}
