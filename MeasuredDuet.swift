import Foundation
import simd

/// A compressed description of actual fingertip motion. The source samples
/// are shoulder-relative metres, reflected so +x always means outwards.
/// Retain four directions only, not candidate curves or the user's words.
struct MeasuredDuet {
    enum Direction {
        case out,inward,up,down,forward,back
        init?(_ v:SIMD3<Float>){
            let a=abs(v.x),b=abs(v.y),c=abs(v.z)
            guard v.x.isFinite,v.y.isFinite,v.z.isFinite,max(a,b,c)>=0.005 else{return nil}
            if a>=b && a>=c {self=v.x>0 ? .out:.inward}
            else if b>=c {self=v.y>0 ? .up:.down}
            else {self=v.z>0 ? .forward:.back}
        }
        func word(_ en:Bool)->String {
            switch self {
            case .out:return en ? "outward":"往外展"
            case .inward:return en ? "inward":"向内收"
            case .up:return en ? "up":"向上抬"
            case .down:return en ? "down":"向下落"
            case .forward:return en ? "forward":"往前伸"
            case .back:return en ? "back":"往回收"
            }
        }
    }
    struct Pair {
        let left:Direction,right:Direction
        init?(_ left:SIMD3<Float>,_ right:SIMD3<Float>) {
            guard let a=Direction(left),let b=Direction(right) else{return nil}
            self.left=a;self.right=b
        }
        func phrase(_ en:Bool)->String {
            let a=left.word(en),b=right.word(en)
            if a==b {return en ? "both hands moved "+a:"两只手都"+a}
            return en ? "my left hand moved \(a) and my right hand moved \(b)":"左手"+a+"，右手"+b
        }
    }
    let start:Pair,end:Pair
    init?(right:[SIMD3<Float>],left:[SIMD3<Float>]){
        let n=left.count
        guard n==right.count,(16...2500).contains(n) else{return nil}
        // A circular stroke may have returned to its origin at a fixed
        // fraction. Take the first noticeable displacement, with a bounded
        // search at each end, independently for the two measured hands.
        func initialVector(_ path:[SIMD3<Float>],backward:Bool)->SIMD3<Float> {
            let start=backward ? n-1:0
            var picked=SIMD3<Float>.zero
            for i in 1...max(2,(n-1)/4) {
                let j=backward ? start-i:start+i
                let delta=backward ? path[start]-path[j]:path[j]-path[start]
                if !delta.x.isFinite || !delta.y.isFinite || !delta.z.isFinite {return .zero}
                if simd_length_squared(delta)>simd_length_squared(picked){picked=delta}
                if simd_length_squared(picked)>=0.014*0.014 {break}
            }
            return picked
        }
        guard let early=Pair(initialVector(left,backward:false),initialVector(right,backward:false)),
              let late=Pair(initialVector(left,backward:true),initialVector(right,backward:true)) else{return nil}
        start=early;end=late
    }
    func detail(_ en:Bool)->String {
        if en {return "At the start, "+start.phrase(true)+". Near the end, "+end.phrase(true)+"."}
        return "起手时"+start.phrase(false)+"。快收尾时"+end.phrase(false)+"。"
    }
}
