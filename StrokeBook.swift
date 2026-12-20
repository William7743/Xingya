import Foundation
import simd

/// Only a voluntary Save writes a learned motor primitive. A stroke is sensitive:
/// the kinematics can reveal an approximation to the original shape.
final class StrokeBook {
    typealias Point=SIMD2<Float>
    static let capacity=6
    private let maxBytes=96*1024
    struct Shelf:Codable {
        let version:Int
        var items:[LearnedStroke?]
        init(){version=1;items=Array(repeating:nil,count:StrokeBook.capacity)}
    }
    enum Problem:Error {case locked,invalid,full}
    private var shelf=Shelf()
    private var file:PrivateLearningFile?
    private(set) var locked=false
    private(set) var selected:Int?
    private(set) var preview:LearnedStroke?
    private(set) var composition:StrokeImagination.Candidate?
    private var lastIdea:Int?
    private(set) var suggestion:StrokeRecall.Match?
    private(set) var rejected=false
    private(set) var input=[Point]()
    private(set) var plan:AirPen?
    private(set) var learned=[Point]()
    private(set) var miniatures=Array(repeating:[Point](),count:capacity)
    private(set) var durationMS=0.0
    var count:Int {shelf.items.compactMap{$0}.count}
    var canSave:Bool {selected==nil && preview != nil && plan != nil && !locked && file != nil && count<Self.capacity}
    var recallPending:Bool {suggestion != nil}
    var summary:String {
        if locked {return "无法读取原存档，暂时只在内存中学习"}
        if let idea=composition {
            return "用第 \(idea.first+1) 笔和第 \(idea.second+1) 笔创作"
        }
        if let guess=suggestion {return "第 \(guess.index+1) 笔 · 开头约占 \(Int(guess.fraction*100))%"}
        if let n=selected {return "第 \(n+1) 笔 · 已保存到本机"}
        if let x=preview {return String(format:"%d 个基函数 · 拟合 %.1f ms",x.unitCount,durationMS)}
        return rejected ? "这次没有可用的候选":"松开鼠标即可试学"
    }
    init(file url:URL?) {
        guard let url else{return}
        let disk=PrivateLearningFile(url:url);self.file=disk
        do {
            guard let source=try disk.loadData(maximum:maxBytes) else{return}
            let model=try JSONDecoder().decode(Shelf.self,from:source)
            guard model.version==1,model.items.count==Self.capacity else{throw Problem.invalid}
            var examples=miniatures
            for (i,x) in model.items.enumerated() {
                if let x {
                    guard x.isValid else{throw Problem.invalid}
                    let pts=x.path
                    guard Self.sane(pts),AirPen(strokes:[pts]) != nil else{throw Problem.invalid}
                    examples[i]=pts
                }
            }
            shelf=model;miniatures=examples
        }catch{locked=true}
    }
    private func commit(_ next:Shelf)throws {
        guard let file,!locked else{throw Problem.locked}
        if !next.items.contains(where:{$0 != nil}) {try file.clear()}
        else {
            let bytes=try JSONEncoder().encode(next)
            guard bytes.count<=maxBytes else{throw Problem.invalid}
            try file.saveData(bytes)
        }
        shelf=next
    }
    @discardableResult func save()throws->Int {
        guard let stroke=preview,selected==nil,stroke.isValid,plan != nil else{throw Problem.invalid}
        guard let i=shelf.items.firstIndex(where:{$0==nil}) else{throw Problem.full}
        var next=shelf;next.items[i]=stroke;try commit(next)
        selected=i;miniatures[i]=learned
        return i
    }
    func erase(_ i:Int)throws {
        guard shelf.items.indices.contains(i),shelf.items[i] != nil else{throw Problem.invalid}
        var next=shelf;next.items[i]=nil;try commit(next)
        miniatures[i]=[]
        if selected==i {reset()}
    }
    func reset(){
        input=[];preview=nil;selected=nil;learned=[];suggestion=nil;composition=nil;plan=nil;rejected=false;durationMS=0
    }
    /// Reset is in-memory only. Delete is a separate, explicit UI operation.
    private static func sane(_ pts:[Point])->Bool {
        (2...1024).contains(pts.count) && pts.allSatisfy{$0.x.isFinite && $0.y.isFinite && abs($0.x)<=1.25 && abs($0.y)<=1.25}
    }
    @discardableResult func select(_ i:Int)->Bool {
        guard shelf.items.indices.contains(i),let value=shelf.items[i],let p=AirPen(strokes:[miniatures[i]]) else{return false}
        reset();selected=i;preview=value;learned=miniatures[i];plan=p;return true
    }
    @discardableResult func compose(rates:[Float],gaze:Float)->Bool {
        let start=ProcessInfo.processInfo.systemUptime
        let options=StrokeImagination.combine(shelf.items,rates:rates,gaze:gaze,last:lastIdea)
        for idea in options.prefix(3) {
            let points=idea.shape.path
            guard let pen=AirPen(strokes:[points]) else{continue}
            reset();preview=idea.shape;composition=idea;lastIdea=idea.identity
            plan=pen;learned=points
            durationMS=(ProcessInfo.processInfo.systemUptime-start)*1000
            return true
        }
        return false
    }
    @discardableResult func observe(_ samples:[Point],guess:Bool)->Bool {
        reset()
        guard Self.sane(samples),samples.allSatisfy({(0...1).contains($0.x) && (0...1).contains($0.y)}) else{rejected=true;return false}
        let start=ProcessInfo.processInfo.systemUptime
        defer{durationMS=(ProcessInfo.processInfo.systemUptime-start)*1000}
        if guess {
            let indexes=miniatures.indices.filter{!miniatures[$0].isEmpty}
            let full=indexes.map{miniatures[$0]}
            guard let result=StrokeRecall.identify(samples,among:full),indexes.indices.contains(result.index),
                  result.fraction.isFinite,(0...1).contains(result.fraction),result.confidence.isFinite,
                  (0...1).contains(result.confidence),select(indexes[result.index]) else{
                input=samples;rejected=true;return false
            }
            input=samples
            suggestion=StrokeRecall.Match(index:indexes[result.index],fraction:result.fraction,confidence:result.confidence)
        }else{
            input=samples
            guard let x=LearnedStroke.fit(samples),x.isValid else{rejected=true;return false}
            let shape=x.path
            guard Self.sane(shape),let p=AirPen(strokes:[shape]) else{rejected=true;return false}
            preview=x;learned=shape;plan=p
        }
        return true
    }
}

/// Strictly opt-in capture of Vision's numeric fingertip landmarks. The camera
/// itself has a separate lifetime and is never started by this collector.
struct TipLesson {
    typealias Point=SIMD2<Float>
    enum State:Equatable {
        case ready(Int),capturing(Int),failed(String),complete
    }
    private(set) var state:State = .ready(3)
    private(set) var points=[Point]()
    private var latest = -Double.infinity
    let began:Double
    let prep=2.8,duration=4.2
    init(time:Double){began=time}
    private mutating func abort(_ note:String) {
        points.removeAll(keepingCapacity:false);state = .failed(note)
    }
    private var running:Bool {
        switch state {case .ready,.capturing:return true;default:return false}
    }
    mutating func input(_ p:Point?,hands:Int,sample:Double,at now:Double) {
        guard running,now.isFinite,sample.isFinite,sample>latest,now>=sample,now-sample<=0.40,
              sample>=began+prep,sample<began+prep+duration else{return}
        guard hands==1,let p,p.x.isFinite,p.y.isFinite,(0...1).contains(p.x),(0...1).contains(p.y) else{
            abort("手指丢失或有多只手，已放弃这次示范。");return
        }
        guard points.isEmpty ? sample-began-prep<=0.40:sample-latest<=0.36 else{
            abort("食指信号中断，请保持在取景范围内。");return
        }
        guard points.count<256 else{abort("采样异常，请重试。");return}
        if let old=points.last,simd_distance(p,old)>0.34 {
            abort("两次定位相隔太远，请画慢一点。");return
        }
        latest=sample
        points.append(p)
    }
    mutating func tick(_ now:Double) {
        guard running,now.isFinite,now>=began else{return}
        let elapsed=now-began-prep
        if elapsed<0 {state = .ready(Int(ceil(-elapsed)));return}
        if elapsed>=duration {
            guard points.count>=17,latest>=began+prep+duration-0.38 else{abort("取到的示范不完整，请慢一点再试。");return}
            state = .complete;return
        }
        if points.isEmpty ? elapsed>0.55 : now-latest>0.48 {abort("没有持续看清食指，已停止。");return}
        state = .capturing(Int(ceil(duration-elapsed)))
    }
}
