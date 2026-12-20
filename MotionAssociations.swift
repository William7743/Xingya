import Foundation

/// Only discrete, directly requested movements enter this on-device predictor.
/// It has no control of playback, tool calls, audio, camera or the filesystem.
struct MotionAssociations {
    static let width=32,limit=180
    struct Prediction:Equatable {
        let action:Int,source:[Int],examples:Int
        let evidence:Float
    }
    private struct Association:Codable {
        var cue:[Int]
        var weights=[Float](repeating:0,count:MotionAssociations.width)
        var observations=0,last=0,penultimate=0
        var previous = -1
        mutating func learn(_ action:Int,_ step:Int) {
            // Delta rule on winner-take-all context units. Unseen targets
            // compete with the previous winner as the user changes habits.
            let gain=max(0.43,1/Float(1+observations))
            for i in weights.indices {weights[i]+=gain*((i==action ? 1:0)-weights[i])}
            observations=min(4000,observations+1);penultimate=last;last=step;previous=action
        }
        func recall(_ step:Int)->Prediction?{
            guard observations>=2,step>=last,step-last<160 else{return nil}
            if cue.count==1 && observations==2 && step-penultimate>14 {return nil}
            var best:Float = -1,runner:Float = -1,winner = -1
            for (i,value) in weights.enumerated() {
                if value>best {runner=best;best=value;winner=i}
                else if value>runner {runner=value}
            }
            // An unexpected next step cancels the old guess immediately.
            guard winner==previous,best>=0.74,best-runner>=0.52 else{return nil}
            return Prediction(action:winner,source:cue,examples:observations,evidence:best)
        }
    }
    private struct Bank:Codable {
        var version=1,step=0
        var units=[Association]()
    }
    private var bank=Bank()
    private(set) var recent=[Int]()
    private var lastInput:TimeInterval?
    var size:Int {bank.units.count}
    var examples:Int {bank.step}
    static func isValid(_ code:Int)->Bool { code>=0 && code<width }
    private func joins(_ time:TimeInterval)->Bool {
        guard let old=lastInput else{return false}
        return time.isFinite && time>=old && time-old<=45
    }
    mutating func pause() {recent=[];lastInput=nil}
    mutating func observe(_ action:Int,at time:TimeInterval) {
        guard Self.isValid(action),time.isFinite else{pause();return}
        if !joins(time) {pause()}
        if bank.step>=1_000_000 {
            let cutoff=bank.step-256
            bank.units.removeAll{$0.last<cutoff}
            for i in bank.units.indices {bank.units[i].last-=cutoff}
            bank.step-=cutoff
        }
        bank.step+=1
        for start in recent.indices {
            let key=Array(recent[start...])
            if let i=bank.units.firstIndex(where:{$0.cue==key}) {
                if bank.step-bank.units[i].last>=160 {bank.units[i]=Association(cue:key)}
                bank.units[i].learn(action,bank.step)
            }else{
                if bank.units.count>=Self.limit,let id=bank.units.indices.min(by:{bank.units[$0].last<bank.units[$1].last}){bank.units.remove(at:id)}
                var unit=Association(cue:key)
                unit.learn(action,bank.step)
                bank.units.append(unit)
            }
        }
        recent=Array((recent+[action]).suffix(3));lastInput=time
    }
    func prediction(at time:TimeInterval)->Prediction?{
        guard joins(time) else{return nil}
        var contrary:Int?
        for start in recent.indices {
            let key=Array(recent[start...])
            guard let unit=bank.units.first(where:{$0.cue==key}),bank.step-unit.last<160 else{continue}
            if unit.observations<2 {
                if let other=contrary,other != unit.previous {return nil}
                contrary=unit.previous;continue
            }
            guard let value=unit.recall(bank.step),contrary==nil || contrary==value.action else{return nil}
            return value
        }
        return nil
    }
    /// No transcript, spoken label, wall-clock time, or current context is saved.
    func snapshot()->Data? {
        guard !bank.units.isEmpty else{return nil}
        return try? JSONEncoder().encode(bank)
    }
    static func load(_ data:Data?)->MotionAssociations {
        var result=MotionAssociations()
        guard let data,data.count<=160_000,
              let b=try? JSONDecoder().decode(Bank.self,from:data),b.version==1,
              (1...1_000_000).contains(b.step),b.units.count<=limit else{return result}
        var seen=Set<[Int]>()
        for u in b.units {
            guard (1...3).contains(u.cue.count),u.cue.allSatisfy(isValid),seen.insert(u.cue).inserted,
                  u.weights.count==width,u.weights.allSatisfy({$0.isFinite && $0>=0 && $0<=1}),
                  abs(u.weights.reduce(0,+)-1)<0.0001,(1...b.step).contains(u.last),
                  (1...4000).contains(u.observations),u.observations<=u.last,
                  (0..<u.last).contains(u.penultimate),(u.observations<2)==(u.penultimate==0),
                  isValid(u.previous),u.weights[u.previous]>=0.42 else{return result}
        }
        result.bank=b;return result
    }
}
