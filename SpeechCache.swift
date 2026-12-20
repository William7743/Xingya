import Foundation

/// Main-thread lookup and bounded hot cache. Disk, WAV envelope and phoneme
/// decoding run on one serial queue; completion always returns on main.
final class SpeechCache {
    struct Clip {let wav:Data,envelope:SpeechEnvelope,motion:SpeechMotion}
    private struct Entry:Decodable {let text:String,file:String}
    private struct Index:Decodable {let version:Int,entries:[Entry]}
    static let shared=SpeechCache(directory:resourceURL.deletingLastPathComponent().appendingPathComponent("Voice/Cache"))
    private let directory:URL,hotByteLimit:Int
    private let reader=DispatchQueue(label:"local.xingya.speech-cache",qos:.userInitiated)
    private var files=[String:String](),clips=[String:Clip](),order=[String]()
    private var pending=[String:[(Clip?)->Void]]()
    private(set) var hotWavBytes=0
    init(directory:URL,hotByteLimit:Int=4*1024*1024) {
        self.directory=directory;self.hotByteLimit=max(0,hotByteLimit)
        guard let bytes=try? Data(contentsOf:directory.appendingPathComponent("index.json")),
              let index=try? JSONDecoder().decode(Index.self,from:bytes),index.version==1 else{return}
        for e in index.entries where !e.file.contains("/") && e.file.hasSuffix(".vsm") {
            files[Self.key(e.text)]=e.file
        }
    }
    private static func key(_ text:String)->String {
        var key=text.replacingOccurrences(of:"’",with:"'").lowercased().split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        let punctuation=Set("。！？!?.，,;；")
        while let last=key.last,punctuation.contains(last) {key.removeLast()}
        return key
    }
    private func touch(_ key:String) {order.removeAll{$0==key};order.append(key)}
    /// Hot lookup only. No synchronous file reading or PCM work on this path.
    func clip(_ text:String)->Clip? {
        precondition(Thread.isMainThread)
        let key=Self.key(text)
        guard let clip=clips[key] else{return nil}
        touch(key);return clip
    }
    /// Returns false only when the manifest has no exact phrase. For a known
    /// phrase, delivers its clip (or nil for a corrupt/missing file) on main.
    /// Already-hot clips complete immediately. Duplicate pending loads coalesce.
    @discardableResult func load(_ text:String,completion:@escaping(Clip?)->Void)->Bool {
        precondition(Thread.isMainThread)
        let key=Self.key(text)
        if let clip=clips[key] {touch(key);completion(clip);return true}
        guard let file=files[key] else{return false}
        if pending[key] != nil {pending[key]!.append(completion);return true}
        pending[key]=[completion]
        let url=directory.appendingPathComponent(file)
        reader.async {
            let clip:Clip?=autoreleasepool {
                guard let bytes=try? Data(contentsOf:url,options:.mappedIfSafe),
                      let packet=SpeechPacket(bytes),let motion=packet.motion else{return nil}
                return Clip(wav:packet.wav,envelope:SpeechEnvelope(packet.wav),motion:motion)
            }
            DispatchQueue.main.async {
                if let clip,clip.wav.count<=self.hotByteLimit {
                    while self.hotWavBytes+clip.wav.count>self.hotByteLimit,let oldest=self.order.first {
                        self.order.removeFirst()
                        if let previous=self.clips.removeValue(forKey:oldest) {self.hotWavBytes-=previous.wav.count}
                    }
                    self.clips[key]=clip;self.hotWavBytes+=clip.wav.count;self.touch(key)
                }
                let callbacks=self.pending.removeValue(forKey:key) ?? []
                callbacks.forEach{$0(clip)}
            }
        }
        return true
    }
    /// Only the most common acknowledgements are warmed, on the reader queue.
    /// Other manifest entries remain on disk until first requested.
    func warmGreetings() {
        for text in ["我在。","在听。","你好。","好。","I'm here.","I'm listening.","Hello.","Okay."] {
            load(text){_ in}
        }
    }
}
