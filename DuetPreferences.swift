import Foundation

/// An opt-in replay journal. Only bounded geometric features and binary
/// ratings can enter the file. No words, programs, poses or sensor samples.
struct DuetPreferences {
    private struct Item:Codable {
        let features:[Float]
        let positive:Bool
    }
    private struct Journal:Codable {
        let format:Int
        let items:[Item]
    }
    private let store:PrivateLearningFile?
    private var events=[Item]()
    private(set) var model=DuetTaste()
    private(set) var saved=false,hasFile=false,blocked=false
    var count:Int {events.count}
    static let capacity=64
    init(file:URL?) {
        store=file.map{PrivateLearningFile(url:$0)}
        guard let store else{return}
        do {
            guard let data=try store.loadData(maximum:32768) else{return}
            let state=try JSONDecoder().decode(Journal.self,from:data)
            guard state.format==1,(1...Self.capacity).contains(state.items.count) else{blocked=true;return}
            var next=DuetTaste()
            for entry in state.items {
                guard Self.valid(entry.features),next.rate(entry.features,positive:entry.positive) else{blocked=true;return}
            }
            events=state.items;model=next;saved=true;hasFile=true
        }catch{blocked=true}
    }
    private static func valid(_ vector:[Float])->Bool {
        vector.count==7 && vector.allSatisfy{$0.isFinite && $0>=0 && $0<=1}
    }
    @discardableResult mutating func rate(_ features:[Float],positive:Bool)->Bool {
        guard Self.valid(features) else{return false}
        var m=model
        if count==Self.capacity {
            m=DuetTaste()
            for item in events.dropFirst() {
                guard m.rate(item.features,positive:item.positive) else{return false}
            }
        }
        guard m.rate(features,positive:positive) else{return false}
        if count==Self.capacity {events.removeFirst()}
        events.append(Item(features:features,positive:positive))
        model=m;saved=false;return true
    }
    /// Compare empirical differences only. A score for one dance cannot
    /// establish the user's liking for any particular movement dimension.
    func summary(_ en:Bool)->String? {
        guard !events.isEmpty else{return nil}
        let recent=events.suffix(32)
        let good=recent.filter{$0.positive},bad=recent.filter{!$0.positive}
        guard good.count>=2 && bad.count>=2 else{
            return en ? "I need at least two likes and two dislikes to compare styles." :
                "要比较风格，我还需要凑齐两条喜欢和两条不喜欢。"
        }
        let positiveZH=["动作幅度更大","手向前后移动得更多","手上下移动得更多","双手更像在照镜子","曲线变化更多","双手位置更靠外","指尖移动更快"]
        let negativeZH=["动作幅度更小","前后移动更少","手左右移动得更多","双手比较错开","曲线更简单","双手位置更靠内","指尖移动更慢"]
        let positiveEN=["wider movements","more depth","more vertical movement","more mirror symmetry","more complex curves","hands farther out","faster fingertips"]
        let negativeEN=["smaller movements","less depth","more horizontal movement","less mirror symmetry","simpler curves","hands farther in","slower fingertips"]
        var best=0,difference:Float=0
        for j in 0..<7 {
            let p=good.reduce(Float(0)){$0+$1.features[j]}/Float(good.count)
            let q=bad.reduce(Float(0)){$0+$1.features[j]}/Float(bad.count)
            if abs(p-q)>abs(difference) {difference=p-q;best=j}
        }
        guard abs(difference)>=0.075 else{
            return en ? "The styles you rated have been too close to distinguish." :
                "你两组评价里的动作特征很接近，还看不出明显差别。"
        }
        if en {
            let word=(difference>0 ? positiveEN:negativeEN)[best]
            return "In your last \(recent.count) ratings, dances you liked had \(word) on average. That's one clue."
        }
        let word=(difference>0 ? positiveZH:negativeZH)[best]
        return "比较最近 \(recent.count) 条评价，你点喜欢的那组平均来看，\(word)。这只是一条线索。"
    }
    @discardableResult mutating func save()->Bool{
        guard !blocked,let store,!events.isEmpty else{return false}
        do {
            let data=try JSONEncoder().encode(Journal(format:1,items:events))
            guard data.count<=32768 else{return false}
            try store.saveData(data);saved=true;hasFile=true;return true
        }catch{return false}
    }
    @discardableResult mutating func clear()->Bool {
        events=[];model=DuetTaste();saved=false
        do {try store?.clear();hasFile=false;blocked=false;return true}
        catch{blocked=true;hasFile=true;return false}
    }
}
