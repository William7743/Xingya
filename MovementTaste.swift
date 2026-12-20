import Foundation

/// A small, on-device RBF network for the pace and size of free gestures.
/// Input is a side-independent joint activity profile. Targets are log ratios
/// measured from a gesture the person explicitly adjusted and asked to keep.
/// A novel, scripted, timed or contact-constrained action always retains its
/// exact controller. No utterances, pictures or hand trajectories are stored.
final class MovementTaste {
    struct Profile:Codable {
        let x:[Float]
        var pace:Float?,extent:Float?
        var valid:Bool {
            let mass=x.reduce(Float(0)){$0+$1*$1}
            return x.count==MovementTaste.names.count+2 && x.allSatisfy{$0.isFinite && $0>=0 && $0<=1.0001} &&
              abs(mass-1)<0.002 && (pace != nil || extent != nil) &&
              (pace.map{$0.isFinite && abs($0)<=0.521} ?? true) && (extent.map{$0.isFinite && abs($0)<=0.421} ?? true)
        }
    }
    struct Prediction {let pace:Float,extent:Float}
    enum Axis {case timing,amplitude,both}
    private struct Store:Codable {var version=1;let cells:[Profile]}
    private(set) var cells=[Profile]()
    private let file:URL
    private var original:String?,last:String?
    private static let names=["yaw","nod","tilt","bend","lean","turn","chest","neck","raise","wave","spread","shoulder","elbow","twist","wrist","wristout","fist","grin","splay","flap"]
    static func eligible(_ track:Track)->String? {
        let key=track.key
        if ["left","right"].contains(key){return "raise"}
        if Score.wingFlaps.contains(key){return "flap"}
        if names.contains(key){return key}
        let suffix=String(key.dropFirst())
        if (key.first=="l" || key.first=="r") && names.contains(suffix){return suffix}
        return nil
    }
    static func input(_ score:Score)->[Float]? {
        guard score.duration<=8,score.tracks.count<=9 else{return nil}
        let n=names.count
        var features=[Float](repeating:0,count:n+2)
        for track in score.tracks {
            guard let key=eligible(track),let j=names.firstIndex(of:key) else{return nil}
            let weight:Float=key=="grin" ? 0.17:key=="wave" ? 1.4:1
            let strength=abs(track.a)*weight*sqrt(track.d/score.duration)
            features[j]=max(features[j],strength)
            if track.n>0 {features[n]=max(features[n],strength*0.47)}
            else {features[n+1]=max(features[n+1],strength*0.22)}
        }
        let norm=sqrt(features.reduce(Float(0)){$0+$1*$1})
        guard norm>0.05 else{return nil}
        return features.map{$0/norm}
    }
    init(file:URL){
        self.file=file
        guard let size=try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<64_000,
              let data=try? Data(contentsOf:file),let store=try? JSONDecoder().decode(Store.self,from:data),
              store.version==1,store.cells.count<=24,store.cells.allSatisfy({$0.valid}) else{return}
        cells=store.cells
    }
    private static func similarity(_ a:[Float],_ b:[Float])->Float {
        guard a.count==b.count else{return 0}
        var distance:Float=0
        for i in a.indices {let diff=a[i]-b[i];distance+=diff*diff}
        return exp(-3.35*distance)
    }
    private func write(_ next:[Profile])->Bool {
        guard next.count<=24,next.allSatisfy({$0.valid}) else{return false}
        do {
            let data=try JSONEncoder().encode(Store(cells:next))
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try data.write(to:file,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
            cells=next
            return true
        } catch {return false}
    }
    @discardableResult func clear()->Bool {reset();return write([])}
    func reset(){original=nil;last=nil}
    func predict(_ score:Score)->Prediction? {
        guard !cells.isEmpty,let x=Self.input(score) else{return nil}
        var a:Float=0,b:Float=0,na:Float=0,nb:Float=0
        for cell in cells {
            let k=Self.similarity(x,cell.x)
            guard k>0.48 else{continue}
            let mass=k*k
            if let y=cell.pace {a+=mass*k*y;na+=mass}
            if let y=cell.extent {b+=mass*k*y;nb+=mass}
        }
        guard na+nb>0 else{return nil}
        return Prediction(pace:exp(a/max(na,0.01)),extent:exp(b/max(nb,0.01)))
    }
    /// Begin a new correction interval only for a direct local gesture. Exact
    /// speed or amplitude wording suppresses automatic adjustments.
    func begin(_ script:String,phrase:String)->String {
        reset()
        guard !phrase.hasPrefix("@"),let s=Score(script),Self.input(s) != nil else{return script}
        original=script;last=script
        guard let out=predict(s),
              phrase.range(of:#"快|慢|速度|节奏|幅度|用力|轻轻|使劲|大一点|小一点|秒|分钟|[0-9]|\b(?:slow\w*|fast\w*|quick\w*|gently|gentle|soft\w*|hard|bigger|smaller|seconds?|minutes?|pace|speed|normal\w*)\b"#,options:[.regularExpression,.caseInsensitive])==nil else{return script}
        let result="@motion "+s.tracks.map{t in
            let m=limit(t.a*out.extent,-1,1)
            return "\(t.key) \(t.t*out.pace) \(t.d*out.pace) \(m) \(Int(t.n))"
        }.joined(separator:";")
        guard Score(result) != nil else{return script}
        last=result;return result
    }
    // A correction preserves joint identities, sequence and repeat counts.
    // Other follow-ups such as 'the opposite side' end this training interval.
    func adjusted(_ script:String,from earlier:String?){
        guard let before=original,let last,earlier==last,
              let a=Score(before),let b=Score(script),Self.ratios(a,b) != nil else{reset();return}
        self.last=script
    }
    private static func ratios(_ base:Score,_ new:Score)->Prediction? {
        guard base.tracks.count==new.tracks.count else{return nil}
        let pace=new.duration/base.duration
        guard pace.isFinite,pace>0 else{return nil}
        var actual:Float=0,expected:Float=0
        for (a,b) in zip(base.tracks,new.tracks) {
            guard a.key==b.key,a.n==b.n,abs(a.t*pace-b.t)<0.002,abs(a.d*pace-b.d)<0.002,a.a*b.a>=0 else{return nil}
            actual+=abs(b.a);expected+=abs(a.a)
        }
        guard actual>0,expected>0 else{return nil}
        return Prediction(pace:pace,extent:actual/expected)
    }
    func teachingPair(_ program:String?)->Prediction? {
        guard let old=original,let last,last==program,let a=Score(old),let b=Score(last) else{return nil}
        return Self.ratios(a,b)
    }
    enum Lesson {case needsExample,couldNotSave,learned(Prediction)}
    func teach(_ program:String?,_ axis:Axis)->Lesson {
        guard let old=original,let source=Score(old),let x=Self.input(source),
              let change=teachingPair(program) else{return .needsExample}
        let time=axis != .amplitude && abs(change.pace-1)>0.018
        let scale=axis != .timing && abs(change.extent-1)>0.018
        guard time || scale else{return .needsExample}
        var record=Profile(x:x)
        var data=cells
        if let i=data.indices.max(by:{Self.similarity(data[$0].x,x)<Self.similarity(data[$1].x,x)}),
           Self.similarity(data[i].x,x)>0.972 {record=data.remove(at:i)}
        if time {record.pace=limit(log(change.pace),-0.52,0.52)}
        if scale {record.extent=limit(log(change.extent),-0.42,0.42)}
        data.append(record)
        guard write(Array(data.suffix(24))) else{return .couldNotSave}
        let actual=predict(source) ?? change
        return .learned(actual)
    }
}
