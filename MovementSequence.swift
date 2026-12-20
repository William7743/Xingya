import Foundation

/// Connect numeric scores and taught arm trajectories without a remote
/// request. A single score is preferred so it can itself be named, mirrored
/// and edited using the existing controller.
final class MovementSequence {
    enum Step {
        case score(String,Score),arms(ImitationClip)
        var duration:Double {
            switch self {
            case .score(_,let s):return Double(s.duration)
            case .arms(let clip):return clip.duration+0.87
            }
        }
    }
    private(set) var queue=[Step]()
    private var token=0,deadline:G=0
    func clear(){queue.removeAll();token=0}
    private static func joined(_ items:[Step])->String?{
        var rows=[String](),offset:Float=0
        for step in items {
            guard case .score(_,let program)=step else{return nil}
            for k in program.tracks {
                rows.append("\(k.key) \(offset+k.t) \(k.d) \(k.a) \(Int(k.n))")
            }
            offset+=program.duration+0.16
        }
        let source="@motion "+rows.joined(separator:";")
        return Score(source) != nil ? source:nil
    }
    private func start(_ item:Step,on host:Companion)->Bool {
        switch item {
        case .score(let source,_):return host.acceptMotion(source,exact:true)
        case .arms(let clip):return host.lesson.replay(clip:clip)
        }
    }
    func play(_ items:[Step],on host:Companion)->Bool{
        guard (2...4).contains(items.count),items.reduce(0.0,{$0+$1.duration})<24,
              !host.pet.busy,!host.lesson.enabled,!host.signals.teaching else{return false}
        for (i,item) in items.enumerated(){
            if case .score(_,let score)=item {
                if i<items.count-1 && score.tracks.contains(where:{($0.key=="recline" || $0.key=="drawblade") && $0.a>0}) {return false}
            }else if case .arms(let clip)=item {
                guard ArmDemonstration.valid(clip,host.pet.body) else{return false}
            }
        }
        host.autonomousInterruption?()
        clear()
        if let script=Self.joined(items){return host.acceptMotion(script,exact:true)}
        guard start(items[0],on:host) else{return false}
        queue=Array(items.dropFirst());token=host.revision;deadline=now()+33
        return true
    }
    func tick(_ host:Companion){
        guard !queue.isEmpty else{return}
        let p=host.pet!
        guard token==host.revision,now()<deadline,!p.nap,!p.examining,!p.drag,!host.lesson.enabled,!p.busy,!host.signals.teaching else{clear();return}
        guard p.live==nil,p.goal==nil,!p.arms.active,!p.rest.moving else{return}
        let item=queue.removeFirst()
        if start(item,on:host){token=host.revision}
        else {clear();host.status.stringValue="当前姿势下不能继续这组动作"}
    }
}
extension Companion {
    /// Recognize only explicit, fully specified chains. Neither quoted words,
    /// narration nor an unknown clause may turn into a partial performance.
    func namedSequence(_ input:String,alt:String,key:DialogueKey,spoken:Bool)->String?{
        guard !repertoire.items.isEmpty,input.count<=160 else{return nil}
        var raw=key.words
        guard raw.range(of:#"然后|接着|之后|最后|再|\bthen\b"#,options:.regularExpression) != nil else{return nil}
        if case .show(let name)=Repertoire.request(key),repertoire.find(name) != nil {return nil}
        raw=raw.cueRegexReplace(of:#"^(?:先|首先|first\s+)"#,with:"",options:.regularExpression)
        let words=raw.cueRegexReplace(of:#"(?:[，,、 ]*(?:然后再?|接着|之后|最后|再)[，,、 ]*|[, ]+(?:and +)?then[, ]+)"#,with:"\n",options:.regularExpression).components(separatedBy:"\n")
        guard words.count>1 else{return nil}
        let parsed=words.map{Repertoire.request(DialogueKey($0))}
        func lookup(_ q:Repertoire.Request?)->NamedMovement?{
            if case .show(let name)=q {return repertoire.find(name)}
            return nil
        }
        guard parsed.contains(where:{lookup($0) != nil}) else{return nil}
        let error=key.english ? "I couldn't verify the full sequence. Please give me one move at a time.":"这组动作我没完全听清，先不做。可以分开告诉我。"
        func veto(_ text:String)->Bool{
            let normalized=text.lowercased().replacingOccurrences(of:"play my move ",with:"play ").replacingOccurrences(of:"perform my move ",with:"perform ").replacingOccurrences(of:"replay my move ",with:"replay ")
            return SpokenCue.veto(normalized)
        }
        guard words.count<=4,!veto(input),!spoken || (!veto(alt) && !SpokenGrammar.blocksConversation(input) &&
              !SpokenGrammar.blocksConversation(alt) && !SpokenGrammar.explicitConflict(input,alt)) else{return error}
        var items=[MovementSequence.Step]()
        for (word,ref) in zip(words,parsed) {
            if let entry=lookup(ref) {
                if let code=entry.program,let score=Score(code) {items.append(.score(code,score))}
                else if let clip=entry.demonstration {items.append(.arms(clip))}
                else{return error}
            }else{
                let piece=word.trimmingCharacters(in:.whitespacesAndNewlines)
                guard ref==nil,!piece.hasPrefix("@"),let cue=Cue(piece),!cue.stop else{return error}
                let program=skillReplay?(cue.code) ?? cue.code
                guard let score=Score(program) else{return error}
                items.append(.score(program,score))
            }
        }
        return sequence.play(items,on:self) ? (key.english ? "Let me try.":"我试试。"):error
    }
}
