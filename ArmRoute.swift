import Foundation
import simd

struct ArmRoute {
    let left:Bool
    let duration:Double
    let sample:(Double)->V
    let source:String
    let attempted:Int
    let usedCortex:Bool
    let usedFly:Bool
    let sector:Int?
    var preview:[V] {(0...100).map{sample(duration*Double($0)/100.0)}}

    /// Evaluate a small set of fresh three-dimensional curves in the learned
    /// model. The visible arm is untouched during planning. Scoring favors
    /// under-sampled directions and first-pass error that can be corrected.
    static func propose(left:Bool,seed:UInt64,regional:[Float],fly:Float?,map:LearnedArmMap,reflex:ArmReflex)->ArmRoute?{
        let rates=regional.count==95 && regional.allSatisfy{$0.isFinite} ? regional:[]
        let maximum=rates.max() ?? 0
        let neural=maximum>0.0001
        let heading=(fly?.isFinite == true) ? limit(fly!, -1,1):0
        var random=ArmVariation(state:seed)
        var winner:ArmRoute?,best:Float = -1
        for i in 0..<8 {
            let sector=(i+Int(seed & 7))%8
            let side=V(sector&1 == 0 ? -1:1,sector&2 == 0 ? -1:1,sector&4 == 0 ? -1:1)
            let a=neural ? rates[(17*i+3)%95]/maximum:0
            let b=neural ? rates[(31*i+17)%95]/maximum:0
            let c=neural ? rates[(11*i+5)%95]/maximum:0
            let phi=Float.pi*random.signed()+a*1.15
            let twist=Float.pi*random.signed()+b*1.5+heading*0.45
            let drift=side*V(0.23,0.23,0.26)
            let radius=V(0.58+random.signed()*0.102,0.52+random.signed()*0.13,0.51+random.signed()*0.13)
            let harmonic=Float(1+((i+Int(seed%3))%2))
            let zphase=random.signed()*Float.pi+c
            let seconds=3.35+Double(harmonic)*0.38+Double(a)*0.31
            let trajectory:(Double)->V = { t in
                let x=max(0,min(1,Float(t/seconds)))
                let p=2*Float.pi*x*x*(3-2*x)
                let u=sin(p+phi)
                let v=cos(harmonic*p+twist)
                let w=sin(p+zphase+0.43*sin(2*p+phi))
                return drift+radius*V(u,v,w)
            }
            var benefit:Float=0,effort:Float=0,valid=true
            var last:ArmReflex.Observation?
            for k in 0...18 {
                let p=trajectory(Double(k)*seconds/18)
                let goal=map.workspace.point(p)
                guard let answer=reflex.solve(goal,map:map,last:last),answer.error<=0.00175 else{valid=false;break}
                let gap=simd_length(map.forward(reflex.feedforward(goal,map:map))-goal)
                benefit+=0.52*reflex.curiosity(p)+0.48*min(1,gap/0.030)
                if let last {effort+=simd_length(answer.angles-last.angles)}
                last = .init(point:goal,angles:answer.angles)
            }
            guard valid else{continue}
            let direction=heading*(left ? 1:-1)*side.x
            let score=benefit/19+0.038*direction+0.027*b-0.014*effort
            if score>best {
                best=score
                winner=ArmRoute(left:left,duration:seconds,sample:trajectory,source:"自主选题",attempted:8,usedCortex:neural,usedFly:fly?.isFinite==true,sector:sector)
            }
        }
        return winner
    }
}
