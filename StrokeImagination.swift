import Foundation
import simd

/// A request to invent a *new* single stroke is local and explicit. The neural
/// snapshot selects a mixture, but never authorizes saving or performing it.
struct StrokeImagination {
    struct Candidate {
        let first:Int,second:Int
        let fraction:Float
        let distance:Float
        let shape:LearnedStroke
        var identity:Int {first*10+second}
        var pair:String {"第 \(first+1) 笔和第 \(second+1) 笔"}
    }
    typealias P=SIMD2<Float>
    private static func normalized(_ points:[P])->[P]? {
        guard points.count>8 else{return nil}
        let center=points.reduce(P.zero,+)/Float(points.count)
        let centered=points.map{$0-center}
        var norm:Float=0
        for p in centered{norm+=simd_length_squared(p)}
        norm=sqrt(norm/Float(points.count))
        guard norm>0.056,norm.isFinite else{return nil}
        return centered.map{$0/norm}
    }
    private static func distance(_ a:[P],_ b:[P])->Float {
        guard a.count==b.count else{return 0}
        var m:Float=0
        for i in a.indices {m+=simd_distance_squared(a[i],b[i])}
        return sqrt(m/Float(a.count))
    }
    /// Compare normalized curves including direction. This avoids accepting
    /// an enlarged or translated copy of a stored example as a new idea.
    static func combine(_ bank:[LearnedStroke?],rates:[Float],gaze:Float,last:Int?=nil)->[Candidate] {
        guard rates.count==95,bank.count<=6,gaze.isFinite,rates.allSatisfy({$0.isFinite && $0>=0}),
              rates.max() ?? 0>0 else{return []}
        let compressed=rates.map{log1p(min(200,$0))}
        let avg=compressed.reduce(0,+)/95
        let pattern=compressed.map{$0-avg}
        let norm=sqrt(max(0.1,pattern.reduce(Float(0)){$0+$1*$1}))
        func signal(_ frequency:Float)->Float {
            var projection:Float=0
            for i in pattern.indices {
                projection+=pattern[i]*cos(frequency*Float(i)*2*Float.pi/95)
            }
            return tanh(projection/norm)
        }
        let style=signal(3),activity=signal(5)
        let code=signal(7)+min(1,max(-1,gaze))*0.55
        let reference=bank.map{x->[P]? in guard let x else{return nil};return normalized(x.path)}
        var list=[(Candidate,Float)]()
        for i in bank.indices {
            guard let a=bank[i],let u=reference[i] else{continue}
            for j in bank.indices where j>i {
                guard let b=bank[j],let v=reference[j],distance(u,v)>0.40 else{continue}
                let part=0.5+0.19*tanh(code+style*0.65+0.22*sin(Float(i*10+j)))
                guard let merged=a.interpolated(with:b,part:part),let path=normalized(merged.path) else{continue}
                var nearest=Float.infinity
                for exemplar in reference.compactMap({$0}) {nearest=min(nearest,distance(path,exemplar))}
                guard nearest>0.135 else{continue}
                var extent:Float=0
                for k in 1..<path.count{extent+=simd_distance(path[k-1],path[k])}
                let wanted:Float=6.6+2.1*activity
                let shapeScore=1/(1+abs(extent-wanted)*0.32)
                let value=Candidate(first:i,second:j,fraction:part,distance:nearest,shape:merged)
                let score=shapeScore*0.65+min(0.90,nearest)*0.35-(last==value.identity ? 0.26:0)
                list.append((value,score))
            }
        }
        return list.sorted{a,b in a.1==b.1 ? a.0.identity<b.0.identity:a.1>b.1}.map{$0.0}
    }
}
