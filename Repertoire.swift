import Cocoa

/// The durable vocabulary is opt-in. Only the chosen short name and a validated
/// set of numeric motion tracks (or arm angles) are stored in this file.
struct NamedMovement:Codable,Equatable {
    let name:String
    let program:String?
    let demonstration:ImitationClip?
    var signal:GestureUnit?=nil
    var key:String {Self.key(name)}
    static func key(_ value:String)->String{
        value.precomposedStringWithCanonicalMapping.lowercased().filter{!$0.isWhitespace}
    }
    static func acceptable(_ value:String)->Bool{
        guard (2...20).contains(value.count),value.utf8.count<=66 else{return false}
        return value.range(of:#"^[\p{Han}A-Za-z][\p{Han}A-Za-z0-9 ]*[\p{Han}A-Za-z0-9]$"#,options:.regularExpression) != nil
    }
    var valid:Bool {
        guard Self.acceptable(name),signal?.valid != false else{return false}
        if let program=program {
            return !program.contains("\n") && !program.contains("\r") && Score(program) != nil && demonstration==nil
        }
        return demonstration?.valid==true
    }
}

/// Local, explicit names can refer to motions synthesized by Codex as well as
/// to a camera demonstration. Replaying one never sends the name to a model.
final class Repertoire {
    private struct Book:Codable {var version=1;var items=[NamedMovement]()}
    private let file:URL
    private(set) var items=[NamedMovement]()
    init(file:URL){
        self.file=file
        guard let info=try? file.resourceValues(forKeys:[.fileSizeKey]),let count=info.fileSize,count<1_700_000,
              let raw=try? Data(contentsOf:file),let data=try? JSONDecoder().decode(Book.self,from:raw),data.version==1 else{return}
        var seen=Set<String>()
        for entry in data.items.prefix(24) where entry.valid && seen.insert(entry.key).inserted {items.append(entry)}
    }
    func find(_ name:String)->NamedMovement?{items.first{$0.key==NamedMovement.key(name)}}
    @discardableResult private func commit(_ next:[NamedMovement])->Bool{
        do{
            let data=try JSONEncoder().encode(Book(items:next))
            guard data.count<1_700_000 else{return false}
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try data.write(to:file,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
            items=next;return true
        }catch{return false}
    }
    func add(_ entry:NamedMovement)->Bool{
        guard items.count<24,entry.valid,find(entry.name)==nil else{return false}
        return commit(items+[entry])
    }
    func attach(_ signal:GestureUnit?,to name:String)->Bool{
        guard let i=items.firstIndex(where:{$0.key==NamedMovement.key(name)}) else{return false}
        if let signal {
            guard signal.valid,items[i].signal==nil,
                  items.allSatisfy({$0.signal?.conflicts(signal) != true}) else{return false}
        }
        var next=items;next[i].signal=signal
        return next[i].valid && commit(next)
    }
    func remove(_ name:String)->Bool{
        guard let found=find(name) else{return false}
        return commit(items.filter{$0.key != found.key})
    }
    @discardableResult func clear()->Bool{
        guard !items.isEmpty else{return true}
        return commit([])
    }
    enum Request {
        case name(String),show(String),list
    }
    static func request(_ key:DialogueKey)->Request?{
        let value=key.words
        guard value.count<=70 else{return nil}
        if ["我教过你哪些动作","我的动作库","列出动作库","你记住了哪些动作","what moves have i taught you","list my moves","my moves"].contains(value){return .list}
        let names=["把刚才的动作命名为","把刚才的动作记为","把这个动作记为","把这个动作命名为","把刚才的动作叫做","这个动作叫做","这个动作叫","把这段示范叫做","记为动作","name this move ","save this move as ","call this move ","name that move "]
        for prefix in names where value.hasPrefix(prefix) {
            let title=String(value.dropFirst(prefix.count)).trimmingCharacters(in:.whitespaces.union(.punctuationCharacters))
            return .name(title)
        }
        let recall=["回放动作","表演动作","做一次","做一遍","来一遍","来个","play my move ","perform my move ","replay my move "]
        for prefix in recall where value.hasPrefix(prefix){
            let title=String(value.dropFirst(prefix.count)).trimmingCharacters(in:.whitespaces.union(.punctuationCharacters))
            if !title.isEmpty{return .show(title)}
        }
        return nil
    }
}
extension Companion {
    func repertoireReply(_ key:DialogueKey,parsed:Repertoire.Request?=nil)->String?{
        guard let request=parsed ?? Repertoire.request(key) else{return nil}
        let en=key.english
        switch request {
        case .name(let name):
            guard NamedMovement.acceptable(name) else{return en ? "Use a name with 2 to 20 letters or digits.":"请用 2 到 20 个汉字、字母或数字给动作命名。"}
            if repertoire.find(name) != nil {return en ? "That name is already taken. Please choose another.":"这个名字已经有动作了，请换个名字。"}
            if repertoire.items.count>=24 {return en ? "The local move library is full.":"动作库已满，可以在右键菜单里删去不需要的动作。"}
            let script=context.lastProgram
            let entry=NamedMovement(name:name,program:script,demonstration:script==nil ? lastDemonstration:nil)
            guard entry.valid else{return en ? "Please show me a movement first.":"先让我做一次动作，或者点「跟我学」示范一次。"}
            guard repertoire.add(entry) else{return en ? "I couldn't store that move.":"这个动作没能保存。"}
            rebuild()
            return en ? "Saved. Say “Play my move "+name+"” to see it again.":"已经记在本机了。下次说「做一遍"+name+"」就行。"
        case .list:
            let names=repertoire.items.map{$0.name}
            if names.isEmpty {return en ? "No named moves yet.":"还没有你命名的动作。做完后可以说「把这个动作记为星斩」。"}
            return (en ? "Your moves are ":"我记得这些动作，")+names.joined(separator:en ? ", ":"、")+(en ? ".":"。")
        case .show(let name):
            guard let entry=repertoire.find(name) else{return nil}
            return performNamed(entry) ? (en ? "Let me try.":"我试试。"):(en ? "I can't play that move in this pose.":"这个姿势下暂时不能回放。")
        }
    }
    func performNamed(_ entry:NamedMovement)->Bool {
        guard entry.valid,!pet.busy,!lesson.enabled else{return false}
        if let script=entry.program {return acceptMotion(script,exact:true)}
        guard let clip=entry.demonstration else{return false}
        return lesson.replay(clip:clip)
    }
    @objc func runNamed(_ sender:NSMenuItem){
        guard let name=sender.representedObject as? String,let entry=repertoire.find(name) else{return}
        if !performNamed(entry) {status.stringValue="请先结束其他任务，再回放动作"}
    }
    @objc func removeNamed(_ sender:NSMenuItem){
        guard let name=sender.representedObject as? String,let entry=repertoire.find(name) else{return}
        let confirm=NSAlert()
        confirm.messageText="从动作库移除「"+entry.name+"」？"
        confirm.informativeText="只移除这一个命名动作。"
        confirm.addButton(withTitle:"取消");confirm.addButton(withTitle:"移除")
        if confirm.runModal() == .alertSecondButtonReturn {
            signals.reset()
            status.stringValue=repertoire.remove(name) ? "已从本机动作库移除":"未能移除"
            rebuild()
        }
    }
    @objc func namingHelp(){
        show()
        write("星芽","先给我一条指令，或者点「跟我学」示范。紧接着说「把这个动作记为星斩」。以后说「做一遍星斩」即可回放。只在本机保存名称和动作参数。最多 24 个，右键「我的动作库」里可移除。开启视觉后，还能从动作库选择「教我一个手势」。")
    }
    @objc func importTraining(){
        guard let learner=mind?.learner,!learner.busy,!learner.awaitingChoice else{return}
        let missing=Array(learner.missingTraining.prefix(max(0,36-learner.memo.skills.count)))
        guard !missing.isEmpty else{rebuild();return}
        let alert=NSAlert()
        alert.messageText="补充这台 Mac 上练出的动作？"
        alert.informativeText="保留你已有的版本。将加入 "+missing.map{$0.problem.title}.joined(separator:"、")+"。"
        alert.addButton(withTitle:"补充动作");alert.addButton(withTitle:"取消")
        if alert.runModal() == .alertFirstButtonReturn {
            let count=learner.addTraining()
            status.stringValue="已补充 "+String(count)+" 个动作";mind?.present();rebuild()
        }
    }
    func addRepertoireMenu(){
        let sub=NSMenu(),remove=NSMenu(),train=NSMenu(),detach=NSMenu()
        let header=menu.addItem(withTitle:"我的动作库 · "+String(repertoire.items.count),action:nil,keyEquivalent:"")
        header.submenu=sub
        sub.addItem(withTitle:"如何给动作命名…",action:#selector(namingHelp),keyEquivalent:"").target=self
        sub.addItem(withTitle:"用自己的话描述动作…",action:#selector(motionHintsHelp),keyEquivalent:"").target=self
        sub.addItem(withTitle:"教我节奏和幅度…",action:#selector(preferenceHelp),keyEquivalent:"").target=self
        if !taste.cells.isEmpty {
            sub.addItem(withTitle:"恢复默认动作偏好 · 当前 "+String(taste.cells.count)+" 组…",action:#selector(eraseTaste),keyEquivalent:"").target=self
        }
        if let learner=mind?.learner,!learner.busy,!learner.awaitingChoice {
            let available=min(learner.missingTraining.count,max(0,36-learner.memo.skills.count))
            if available>0 {
                sub.addItem(withTitle:"补充 "+String(available)+" 个本机训练动作…",action:#selector(importTraining),keyEquivalent:"").target=self
            }
        }
        if repertoire.items.isEmpty {return}
        sub.addItem(.separator())
        if signals.teaching {sub.addItem(withTitle:"取消手势教学",action:#selector(stopSignal),keyEquivalent:"").target=self}
        for entry in repertoire.items.reversed(){
            let bind=entry.signal==nil ? train:detach
            let bindAction=entry.signal==nil ? #selector(teachSignal(_:)):#selector(removeSignal(_:))
            let option=bind.addItem(withTitle:entry.name,action:bindAction,keyEquivalent:"")
            option.representedObject=entry.name;option.target=self
            for pair in [(sub,#selector(runNamed(_:))),(remove,#selector(removeNamed(_:)))]{
                let item=pair.0.addItem(withTitle:entry.name,action:pair.1,keyEquivalent:"")
                item.representedObject=entry.name;item.target=self
            }
        }
        sub.addItem(.separator())
        if train.items.count>0 {sub.addItem(withTitle:"教我一个手势…",action:nil,keyEquivalent:"").submenu=train}
        if detach.items.count>0 {sub.addItem(withTitle:"解除手势…",action:nil,keyEquivalent:"").submenu=detach}
        sub.addItem(withTitle:"移除动作…",action:nil,keyEquivalent:"").submenu=remove
    }
}
