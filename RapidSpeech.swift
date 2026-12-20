import Foundation

/// A locally rendered reply uses one voice per sentence and the exact same
/// PCM playback, interruption and echo-cancellation path as Kokoro.
final class RapidSpeech {
    struct Part {
        let text:String,identifier:String
    }
    static func parts(_ text:String)->[Part] {
        var result=[Part](),piece="",hasHan=false
        func flush(){
            let value=piece.trimmingCharacters(in:.whitespacesAndNewlines)
            if value.rangeOfCharacter(from:.alphanumerics) != nil {
                result.append(Part(text:value,identifier:hasHan ? SystemVoiceRenderer.chineseFemale:SystemVoiceRenderer.englishFemale))
            }
            piece="";hasHan=false
        }
        // Keep decimals, short abbreviations and acronyms intact. Break an
        // unusually long utterance at punctuation or natural word boundaries.
        let chars=Array(text)
        for i in chars.indices {
            let c=chars[i];piece.append(c)
            if let u=c.unicodeScalars.first, (0x3400...0x9fff).contains(u.value) || (0x20000...0x323af).contains(u.value) {hasHan=true}
            if "。！？!?\n".contains(c){flush();continue}
            if c=="." && (i+1==chars.count || chars[i+1].isWhitespace) {
                let prior=piece.split(whereSeparator:{$0.isWhitespace}).last?.lowercased() ?? ""
                if !["mr.","mrs.","ms.","dr.","e.g.","i.e.","u.s."].contains(prior){flush();continue}
            }
            if (piece.count>=(hasHan ? 16:56) && "，,、；;".contains(c)) ||
               (piece.count>=130 && (c.isWhitespace || hasHan)) || piece.count>=256 {flush()}
        }
        flush()
        return result
    }
    private let renderer=SystemVoiceRenderer()
    private let work=DispatchQueue(label:"local.xingya.rapid-envelope",qos:.userInitiated)
    private var order=0,primed=false
    private(set) var pending=false
    func prepare(){
        guard !pending,!primed,!renderer.isGenerating else{return}
        let id=order
        renderer.prepare()
        renderer.warmUp(voiceIdentifier:SystemVoiceRenderer.chineseFemale){[weak self] ok in
            guard let self,ok,id==self.order,!self.pending else{return}
            self.renderer.warmUp(voiceIdentifier:SystemVoiceRenderer.englishFemale){[weak self] ready in
                if self?.order==id {self?.primed=ready}
            }
        }
    }
    func cancel(){
        order+=1;pending=false;renderer.cancel()
    }
    func generate(_ text:String,clip:@escaping(Data,SpeechEnvelope,String)->Void,failed:@escaping(String)->Void){
        cancel()
        let units=Self.parts(text)
        guard !units.isEmpty else{failed(text);return}
        pending=true
        submit(units,0,order,clip,failed)
    }
    private func submit(_ units:[Part],_ i:Int,_ id:Int,_ clip:@escaping(Data,SpeechEnvelope,String)->Void,_ failed:@escaping(String)->Void) {
        guard id==order else{return}
        let unit=units[i]
        renderer.render(unit.text,voiceIdentifier:unit.identifier){[weak self] result in
            guard let self,id==self.order else{return}
            switch result {
            case .failure:
                self.pending=false
                // The caller can recover via Kokoro for only the unspoken tail.
                failed(units[i...].map{$0.text}.joined(separator:" "))
            case .success(let output):
                self.work.async{[weak self] in
                    let shape=SpeechEnvelope(output.wav)
                    DispatchQueue.main.async {
                        guard let self,id==self.order else{return}
                        self.pending=i+1<units.count
                        clip(output.wav,shape,unit.identifier)
                        if self.pending && id==self.order {self.submit(units,i+1,id,clip,failed)}
                    }
                }
            }
        }
    }
}
