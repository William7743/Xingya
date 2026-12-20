import Foundation
import AVFoundation

/// Silent local speech rendering. This type never creates a player, engine or
/// audio session and never calls AVSpeechSynthesizer.speak(). Main-thread API.
final class SystemVoiceRenderer {
    struct Clip {
        let wav:Data,voiceIdentifier:String,text:String
        let firstBufferSeconds:Double,totalSeconds:Double,nativeRate:Double
        let samples:Int,wordRanges:[NSRange]
        var duration:Double {Double(samples)/24000}
    }
    enum Failure:Error {case emptyText,unavailableVoice,cancelled,timedOut,unsupportedBuffer,conversionFailed,emptyAudio}
    static let chineseFemale="com.apple.voice.compact.zh-CN.Tingting"
    static let englishFemale="com.apple.voice.compact.en-US.Samantha"
    private final class Job {
        let text:String,voice:String,started:UInt64,completion:(Result<Clip,Failure>)->Void
        private let lock=NSLock()
        private var stopped=false
        var cancelled:Bool {lock.lock();defer{lock.unlock()};return stopped}
        func cancel(){lock.lock();stopped=true;lock.unlock()}
        // The fields below are confined to the single rendering queue.
        var buffers=[AVAudioPCMBuffer](),first:Double?,collector:WordCollector?
        private var words=[NSRange]()
        func addWords(_ ranges:[NSRange]){lock.lock();words.append(contentsOf:ranges);lock.unlock()}
        var wordSnapshot:[NSRange]{lock.lock();defer{lock.unlock()};return words}
        init(_ text:String,_ voice:String,_ completion:@escaping(Result<Clip,Failure>)->Void){
            self.text=text;self.voice=voice;self.completion=completion;started=DispatchTime.now().uptimeNanoseconds
        }
        var elapsed:Double {Double(DispatchTime.now().uptimeNanoseconds-started)/1_000_000_000}
    }
    private final class WordCollector:NSObject,AVSpeechSynthesizerDelegate {
        weak var job:Job?
        let original:AVSpeechUtterance
        init(_ job:Job,_ utterance:AVSpeechUtterance){self.job=job;original=utterance}
        func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,willSpeakRangeOfSpeechString characterRange:NSRange,utterance:AVSpeechUtterance){
            guard let job,!job.cancelled,utterance===original else{return};job.addWords([characterRange])
        }
    }
    private var synthesizer=AVSpeechSynthesizer()
    private var current:Job?
    private let queue=DispatchQueue(label:"local.xingya.system-speech-render",qos:.userInitiated)
    private var voices:[String:AVSpeechSynthesisVoice]?
    var isGenerating:Bool {current != nil}
    private func voice(_ identifier:String)->AVSpeechSynthesisVoice? {
        if voices==nil {voices=Dictionary(AVSpeechSynthesisVoice.speechVoices().filter{$0.gender == .female}.map{($0.identifier,$0)},uniquingKeysWith:{old,_ in old})}
        return voices?[identifier]
    }
    /// Prefetch installed voice metadata without synthesizing or playing audio.
    func prepare(){queue.async{_=self.voice(Self.chineseFemale);_=self.voice(Self.englishFemale)}}
    /// Optional silent priming when the user selects this mode. The small WAV is
    /// discarded. A user render can cancel it; no follow-up job is enqueued.
    @discardableResult func warmUp(voiceIdentifier:String,completion:@escaping(Bool)->Void)->Bool {
        precondition(Thread.isMainThread)
        guard current==nil else{return false}
        let seed=voiceIdentifier==Self.chineseFemale ? "嗯。":"Okay."
        render(seed,voiceIdentifier:voiceIdentifier){result in
            if case .success=result {completion(true)}else{completion(false)}
        }
        return true
    }

    func cancel(){
        precondition(Thread.isMainThread)
        guard let job=current else{return}
        current=nil;job.cancel()
        // A new synthesizer prevents a late stop/finish from clearing the next
        // request. Installed voice assets remain managed by the OS speech service.
        synthesizer.stopSpeaking(at:.immediate);synthesizer=AVSpeechSynthesizer()
        DispatchQueue.main.async {job.completion(.failure(.cancelled))}
    }
    func render(_ text:String,voiceIdentifier:String,timeout:Double=20,
                completion:@escaping(Result<Clip,Failure>)->Void){
        precondition(Thread.isMainThread)
        cancel()
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{
            DispatchQueue.main.async{completion(.failure(.emptyText))};return
        }
        let job=Job(text,voiceIdentifier,completion);current=job
        queue.async {
            guard !job.cancelled else{return}
            guard let voice=self.voice(voiceIdentifier) else{self.fail(job,.unavailableVoice);return}
            DispatchQueue.main.async {
                guard self.current===job,!job.cancelled else{return};self.begin(job,voice:voice)
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+max(1,timeout)){[weak self,weak job] in
            guard let self,let job,self.current===job else{return}
            self.finish(job,.failure(.timedOut))
        }
    }
    private func begin(_ job:Job,voice:AVSpeechSynthesisVoice){
        let utterance=AVSpeechUtterance(string:job.text)
        utterance.voice=voice;utterance.rate=AVSpeechUtteranceDefaultSpeechRate
        utterance.preUtteranceDelay=0;utterance.postUtteranceDelay=0
        job.collector=WordCollector(job,utterance);synthesizer.delegate=job.collector
        synthesizer.write(utterance,toBufferCallback:{[weak self] buffer in
            guard let self,!job.cancelled else{return}
            guard let pcm=buffer as? AVAudioPCMBuffer else{
                self.fail(job,.unsupportedBuffer);return
            }
            let elapsed=job.elapsed
            if pcm.frameLength==0 {
                self.queue.async {
                    guard !job.cancelled else{return}
                    do {
                        let (wav,samples,rate)=try Self.encode(job.buffers)
                        let clip=Clip(wav:wav,voiceIdentifier:job.voice,text:job.text,
                                      firstBufferSeconds:job.first ?? elapsed,totalSeconds:job.elapsed,
                                      nativeRate:rate,samples:samples,wordRanges:job.wordSnapshot)
                        DispatchQueue.main.async {self.finish(job,.success(clip))}
                    }catch let error as Failure {self.fail(job,error)}
                    catch {self.fail(job,.conversionFailed)}
                }
                return
            }
            guard let copy=AVAudioPCMBuffer(pcmFormat:pcm.format,frameCapacity:pcm.frameLength) else{
                self.fail(job,.unsupportedBuffer);return
            }
            copy.frameLength=pcm.frameLength
            let source=UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList)
            let destination=UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
            for i in source.indices {
                guard let from=source[i].mData,let to=destination[i].mData else{
                    self.fail(job,.unsupportedBuffer);return
                }
                memcpy(to,from,Int(source[i].mDataByteSize))
            }
            self.queue.async {
                guard !job.cancelled else{return}
                if job.first==nil {job.first=elapsed};job.buffers.append(copy)
            }
        },toMarkerCallback:{markers in
            guard !job.cancelled else{return}
            let ranges=markers.filter{$0.mark == .word}.map{$0.textRange}
            job.addWords(ranges)
        })
    }
    private func fail(_ job:Job,_ failure:Failure){
        DispatchQueue.main.async{self.finish(job,.failure(failure))}
    }
    private func finish(_ job:Job,_ result:Result<Clip,Failure>){
        precondition(Thread.isMainThread)
        guard current===job,!job.cancelled else{return}
        current=nil
        if case .failure=result {
            job.cancel();synthesizer.stopSpeaking(at:.immediate);synthesizer=AVSpeechSynthesizer()
        }
        job.completion(result)
    }
    private static func encode(_ chunks:[AVAudioPCMBuffer]) throws -> (Data,Int,Double) {
        guard let first=chunks.first else{throw Failure.emptyAudio}
        let format=first.format,total=chunks.reduce(0){$0+Int($1.frameLength)}
        guard total>0,total<Int(UInt32.max),chunks.allSatisfy({$0.format==format}),
              let input=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(total)),
              let target=AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:24000,channels:1,interleaved:true),
              let converter=AVAudioConverter(from:format,to:target) else{throw Failure.conversionFailed}
        input.frameLength=AVAudioFrameCount(total)
        let destination=UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList)
        let bytesPerFrame=Int(format.streamDescription.pointee.mBytesPerFrame)
        var offset=0
        for chunk in chunks {
            let source=UnsafeMutableAudioBufferListPointer(chunk.mutableAudioBufferList)
            for i in source.indices {
                guard let from=source[i].mData,let to=destination[i].mData else{throw Failure.unsupportedBuffer}
                memcpy(to.advanced(by:offset*bytesPerFrame),from,Int(source[i].mDataByteSize))
            }
            offset+=Int(chunk.frameLength)
        }
        let capacity=AVAudioFrameCount(ceil(Double(total)*24000/format.sampleRate)+512)
        guard let output=AVAudioPCMBuffer(pcmFormat:target,frameCapacity:capacity) else{throw Failure.conversionFailed}
        var supplied=false,pcm=Data(),ended=false
        for _ in 0..<8 {
            var error:NSError?
            let status=converter.convert(to:output,error:&error){_,state in
                if supplied {state.pointee = .endOfStream;return nil}
                supplied=true;state.pointee = .haveData;return input
            }
            guard error==nil,status != .error else{throw Failure.conversionFailed}
            if let data=output.int16ChannelData {
                pcm.append(contentsOf:UnsafeRawBufferPointer(start:data[0],count:Int(output.frameLength)*2))
            }
            if status == .endOfStream {ended=true;break}
        }
        guard ended,!pcm.isEmpty,pcm.count<Int(UInt32.max)-36 else{throw Failure.conversionFailed}
        var wav=Data()
        func ascii(_ s:String){wav.append(contentsOf:s.utf8)}
        func u32(_ n:UInt32){var n=n.littleEndian;withUnsafeBytes(of:&n){wav.append(contentsOf:$0)}}
        func u16(_ n:UInt16){var n=n.littleEndian;withUnsafeBytes(of:&n){wav.append(contentsOf:$0)}}
        ascii("RIFF");u32(UInt32(pcm.count+36));ascii("WAVEfmt ");u32(16);u16(1);u16(1)
        u32(24000);u32(48000);u16(2);u16(16);ascii("data");u32(UInt32(pcm.count));wav.append(pcm)
        return (wav,pcm.count/2,format.sampleRate)
    }
}
