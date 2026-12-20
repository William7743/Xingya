import Foundation
import simd

/// A fresh, certified pair of curves in the learned shoulder-relative workspace.
/// Exploration scores concern the learned model's predictions. Actual skeletal
/// errors and clearances are still measured by TwinFlight before learning.
struct DuetIdea {
    let source:String
    let candidateCount:Int
    let plannedSeconds:Double
    let uncovered:Float
    let expectedErrorMM:Float
    let usedCortex:Bool
    let usedFly:Bool
    let features:[Float]

    /// Stable order for an optional online preference estimator.
    static let featureNames=["幅度","深度幅度","竖直取向","镜像同相","谐波复杂度","向外程度","节奏"]
    private static let attempts=12
    private static let samples=20

    static func choose(seed:UInt64,regional:[Float],fly:Float?,map:LearnedArmMap,reflex:ArmReflex,
                       preference:([Float])->Float)->DuetIdea? {
        let signals=Signals(regional,fly)
        let options=proposals(seed:seed,signals:signals,map:map,reflex:reflex)
        // Preferences rank the predicted options, but cannot authorize even
        // one option. The winner must independently pass the full compiler
        // and the continuous learned inverse check below.
        var ranked=[(index:Int,score:Float)]()
        for (index,option) in options.enumerated() {
            let desire=preference(option.estimate.features)
            let bounded=desire.isFinite ? clamp(desire):0.5
            ranked.append((index,option.score+0.42*bounded))
        }
        ranked.sort{a,b in a.score==b.score ? a.index<b.index:a.score>b.score}
        for (index,_) in ranked {
            if let idea=certify(options[index],count:options.count,signals:signals,map:map,reflex:reflex) {return idea}
        }
        return nil
    }

    private static func clamp(_ x:Float)->Float {max(0,min(1,x))}
    private static func quantized(_ x:Float)->Int {Int((Double(x)*1000).rounded())}
    private static func decimal(_ x:Int,sign:Bool=false)->String {
        let value=abs(x),fraction=String(value%1000)
        let prefix=x<0 ? "-":(sign ? "+":"")
        return prefix+String(value/1000)+"."+String(repeating:"0",count:3-fraction.count)+fraction
    }
    private struct Axis {
        // Integer thousandths match the exact decimal constants in source.
        let center,amplitude,cycles,phase,second,secondCycles,secondPhase:Int
        init(center:Float,amplitude:Float,cycles:Float,phase:Float,second:Float,secondCycles:Float,secondPhase:Float) {
            let scale=min(1,(0.91-abs(center))/max(0.001,amplitude+second))
            self.center=DuetIdea.quantized(center)
            self.amplitude=DuetIdea.quantized(amplitude*scale);self.second=DuetIdea.quantized(second*scale)
            self.cycles=DuetIdea.quantized(cycles);self.phase=DuetIdea.quantized(phase)
            self.secondCycles=DuetIdea.quantized(secondCycles);self.secondPhase=DuetIdea.quantized(secondPhase)
        }
        var expression:String {
            func wave(_ amplitude:Int,_ cycles:Int,_ phase:Int)->String {
                let angle=DuetIdea.decimal(cycles)+"*tau*t"+DuetIdea.decimal(phase,sign:true)
                return "+"+DuetIdea.decimal(amplitude)+"*sin("+angle+")"
            }
            let base=DuetIdea.decimal(center)+wave(amplitude,cycles,phase)
            return second<12 ? base:base+wave(second,secondCycles,secondPhase)
        }
        var firstEnergy:Float {Float(amplitude*amplitude)}
        var secondEnergy:Float {second<12 ? 0:Float(second*second)}
        func value(_ t:Double)->Float {
            let first=Double(amplitude)*sin(Double(cycles)*0.001*2*Double.pi*t+Double(phase)*0.001)
            let next=second<12 ? 0:Double(second)*sin(Double(secondCycles)*0.001*2*Double.pi*t+Double(secondPhase)*0.001)
            return Float((Double(center)+first+next)*0.001)
        }
        func derivatives(_ t:Double)->SIMD3<Double> {
            func wave(_ a:Int,_ c:Int,_ p:Int)->SIMD3<Double> {
                let w=Double(c)*0.001*2*Double.pi,u=w*t+Double(p)*0.001,amplitude=Double(a)*0.001
                let co=cos(u),si=sin(u)
                return SIMD3(amplitude*w*co,-amplitude*w*w*si,-amplitude*w*w*w*co)
            }
            let first=wave(amplitude,cycles,phase)
            return second<12 ? first:first+wave(second,secondCycles,secondPhase)
        }
    }
    private struct Shape {
        let axes:[Axis]
        let requested:Float
        func source(_ duration:Double)->String {
            "@path both "+DuetIdea.decimal(Int((duration*1000).rounded()))+" | "+axes.map(\.expression).joined(separator:" | ")
        }
        private func clock(_ u:Double)->Double {u*u*u*(10+u*(-15+6*u))}
        func sample(_ u:Double)->(left:V,right:V) {
            let t=clock(u)
            func hand(_ i:Int)->V {V(axes[i].value(t),axes[i+1].value(t),axes[i+2].value(t))}
            return (hand(0),hand(3))
        }
        /// Estimate a comfortable common time for ranking. This estimate
        /// never acts as a safety certificate. The winning exact expression
        /// is still proved by HandFormula, which can lengthen it further.
        var seconds:Double {
            var peak=SIMD3<Double>.zero
            for i in 0...48 {
                let s=Double(i)/48,t=clock(s)
                let d1=30*s*s*(1-s)*(1-s),d2=60*s*(1-s)*(1-2*s),d3=60*(1-6*s+6*s*s)
                for base in [0,3] {
                    var norm=SIMD3<Double>.zero
                    for axis in axes[base..<base+3] {
                        let d=axis.derivatives(t)
                        let velocity=d.x*d1
                        let acceleration=d.y*d1*d1+d.x*d2
                        let jerk=d.z*d1*d1*d1+3*d.y*d1*d2+d.x*d3
                        let v=SIMD3(velocity,acceleration,jerk);norm+=v*v
                    }
                    peak=simd_max(peak,norm)
                }
            }
            let v=sqrt(peak.x)/1.4,a=sqrt(sqrt(peak.y)/7),j=cbrt(sqrt(peak.z)/64)
            return min(14,ceil(max(Double(requested),1.12*max(v,a,j))*100)/100)
        }
        var complexity:Float {
            let primary=axes.reduce(Float(0)){$0+$1.firstEnergy},secondary=axes.reduce(Float(0)){$0+$1.secondEnergy}
            let cycle=axes.reduce(Float(0)){$0+Float($1.cycles)*0.001}/Float(axes.count)
            return DuetIdea.clamp(0.65*min(1,4*secondary/max(0.00001,primary+secondary))+0.35*(cycle-0.72)/0.87)
        }
    }
    private struct Signals {
        let rates:[Float],heading:Float,usedFly:Bool
        var usedCortex:Bool {!rates.isEmpty}
        init(_ regional:[Float],_ fly:Float?) {
            if regional.count==95 && regional.allSatisfy({$0.isFinite && $0>=0}),
               let peak=regional.max(),peak>0.0001 {
                // Relative activity of a small distributed sample drives
                // phase, plane and depth; no biological area-to-dance claim.
                rates=regional.map{$0/peak}
            }else{rates=[]}
            if let fly,fly.isFinite {heading=max(-1,min(1,fly));usedFly=true}
            else{heading=0;usedFly=false}
        }
        func activity(_ i:Int)->Float {
            if rates.isEmpty {return 0}
            var total:Float=0
            for k in 0..<5 {total+=rates[(i+19*k)%95]}
            return total/5
        }
    }
    /// Stratify each parameter to supply visibly different alternatives even
    /// when the random seed or neural state happens to favor one direction.
    private static func shape(_ i:Int,random:inout ArmVariation,signals:Signals)->Shape {
        func spread(_ stride:Int,_ shift:Int)->Float {
            (Float((i*stride+shift)%attempts)+0.5)/Float(attempts)
        }
        let a=signals.activity((17*i+3)%95),b=signals.activity((31*i+17)%95),c=signals.activity((11*i+5)%95)
        let amount=spread(5,1),depth=spread(7,2),vertical=spread(11,7),coupling=spread(7,8),ornament=spread(5,4)
        let phi=random.signed()*Float.pi+a*1.35
        let relation=(0.04+0.93*coupling)*Float.pi+0.14*random.signed()+0.70*(b-a)
        let baseCycle=0.79+0.39*spread(7,4)+0.06*random.signed()+0.10*c
        let high=0.025+0.20*ornament
        let lean=0.14*(2*vertical-1)+0.21*(a-c)
        let bodySide=Float(i&1==0 ? -1:1),bodyHeight=Float(i&2==0 ? -1:1),bodyDepth=Float(i&4==0 ? -1:1)
        var axes=[Axis]();axes.reserveCapacity(6)
        for hand in 0...1 {
            // First three axes are anatomical left, the last three right.
            let side:Float=hand==0 ? 1:-1
            let shift=hand==0 ? 0:relation
            let cycle=baseCycle+(hand==0 ? 0:0.31*coupling*random.signed())
            let primary=0.31+0.28*amount+0.025*random.signed()
            let x=primary*(1.12-0.38*vertical),y=primary*(0.68+0.49*vertical)
            let z=0.12+0.47*depth+0.04*random.signed()
            let cx=bodySide*(0.12+0.15*spread(5,6))+side*0.16*signals.heading+0.05*random.signed()
            let cy=bodyHeight*(0.11+0.11*spread(7,3))+0.05*random.signed()
            let cz=bodyDepth*(0.10+0.12*spread(11,2))+0.05*random.signed()
            let handPhase=phi+shift
            let secondPhase=phi*0.60+shift*1.6+random.signed()*0.8+c
            axes.append(Axis(center:cx,amplitude:x,cycles:cycle,phase:handPhase,
                             second:high*(0.45+0.35*vertical),secondCycles:2*cycle,secondPhase:secondPhase))
            axes.append(Axis(center:cy,amplitude:y,cycles:cycle,phase:handPhase+Float.pi/2+lean,
                             second:high*(1-0.47*vertical),secondCycles:2*cycle,secondPhase:secondPhase+0.9))
            axes.append(Axis(center:cz,amplitude:z,cycles:cycle,phase:handPhase+0.4+b+side*0.35,
                             second:0.44*high,secondCycles:2*cycle,secondPhase:secondPhase-0.9))
        }
        let seconds=4.6+1.8*spread(11,4)+0.6*(1-c)
        return Shape(axes:axes,requested:seconds)
    }

    private struct Proposal {
        let shape:Shape,source:String,seconds:Double,estimate:Estimate,score:Float
    }
    private struct Estimate {
        let uncovered,initialErrorMM,effort:Float
        let features:[Float]
        let heading:Float
    }
    private static func estimate(_ point:(Double)->(left:V,right:V),seconds:Double,shape:Shape,map:LearnedArmMap,
                                 reflex:ArmReflex,verifyInverse:Bool)->Estimate? {
        var paths=[[V](),[V]()],previous=[ArmReflex.Observation?](repeating:nil,count:2)
        var novelty:Float=0,error:Float=0,effort:Float=0,dist:Float=0
        let dt=Float(seconds/Double(samples))
        for step in 0...samples {
            let sample=point(Double(step)/Double(samples))
            let positions=[sample.left,sample.right]
            for side in 0..<2 {
                let n=positions[side],goal=map.workspace.point(n)
                guard (0..<3).allSatisfy({n[$0].isFinite && abs(n[$0])<0.94}) else{return nil}
                let q=reflex.feedforward(goal,map:map),initial=simd_length(map.forward(q)-goal)
                guard initial.isFinite,initial<0.10 else{return nil}
                novelty+=clamp(reflex.curiosity(n));error+=initial
                if verifyInverse {
                    guard let solved=reflex.solve(goal,map:map,last:previous[side]),solved.error<=0.0018 else{return nil}
                    if let p=previous[side] {
                        let motion=simd_length((solved.angles-p.angles)*map.trainedHalfRange)
                        guard motion.isFinite,motion/dt<=3.2 else{return nil}
                    }
                    previous[side] = .init(point:goal,angles:solved.angles)
                }
                if let last=paths[side].last {
                    let delta=n-last;dist+=simd_length(delta);effort+=simd_length(delta*map.workspace.half)
                }
                paths[side].append(n)
            }
        }
        var extent:Float=0,depth:Float=0,variance=V.zero,centers=[V](),dot:Float=0
        for path in paths {
            var low=V(repeating:1),high=V(repeating:-1),mean=V.zero
            for p in path{low=simd_min(low,p);high=simd_max(high,p);mean+=p}
            mean/=Float(path.count);centers.append(mean)
            let radius=0.5*(high-low)
            extent+=(radius.x+radius.y)*0.25;depth+=radius.z*0.5
            for p in path {let d=p-mean;variance+=d*d}
        }
        var powers=[Float(0),0]
        for k in paths[0].indices {
            let l=paths[0][k]-centers[0],r=paths[1][k]-centers[1]
            dot+=simd_dot(l,r);powers[0]+=simd_length_squared(l);powers[1]+=simd_length_squared(r)
        }
        let norm=sqrt(max(0.000001,powers[0]*powers[1]))
        let synchrony=clamp(0.5+0.5*dot/norm)
        let out=clamp(0.5+0.25*(centers[0].x+centers[1].x))
        let verticality=clamp(variance.y/max(0.000001,variance.x+variance.y))
        let pace=clamp(dist/(2*Float(seconds)*1.4))
        let features=[clamp(extent),clamp(depth),verticality,synchrony,shape.complexity,out,pace]
        guard features.allSatisfy({$0.isFinite}),extent>0.13 else{return nil}
        let count=Float(2*(samples+1))
        return Estimate(uncovered:novelty/count,initialErrorMM:1000*error/count,
                        effort:effort/(2*Float(seconds)),features:features,
                        heading:centers[0].x-centers[1].x)
    }
    private static func proposals(seed:UInt64,signals:Signals,map:LearnedArmMap,reflex:ArmReflex)->[Proposal] {
        guard map.isValid,reflex.isValid,map.trainedHalfRange==LearnedArmRig.halfRange else{return []}
        let area=map.workspace
        guard area.center==ArmStudyData.area.center,area.half==ArmStudyData.area.half else{return []}
        var random=ArmVariation(state:seed),valid=[Proposal]()
        for i in 0..<attempts {
            let route=shape((i+Int(seed%UInt64(attempts)))%attempts,random:&random,signals:signals)
            let seconds=route.seconds
            guard let result=estimate(route.sample,seconds:seconds,shape:route,map:map,reflex:reflex,verifyInverse:false) else{continue}
            let f=result.features,error=clamp(result.initialErrorMM/30)
            let exploration=0.38*result.uncovered+0.29*error
            let choreography=0.055*f[0]+0.038*f[1]+0.022*(1-2*abs(f[3]-0.5))
            let steering=0.048*signals.heading*result.heading+0.035*signals.activity((23*i+9)%95)
            let score=exploration+choreography+steering-0.16*result.effort
            valid.append(Proposal(shape:route,source:route.source(seconds),seconds:seconds,estimate:result,score:score))
        }
        return valid
    }
    private static func certify(_ option:Proposal,count:Int,signals:Signals,map:LearnedArmMap,reflex:ArmReflex)->DuetIdea? {
        guard case .success(let plan)=HandFormula.parse(option.source),plan.side == .both,
              plan.safety.coordinateRanges.allSatisfy({$0.lowerBound>=(-0.94) && $0.upperBound<=0.94}),
              let measured=estimate({plan.sample($0*plan.duration)},seconds:plan.duration,shape:option.shape,map:map,reflex:reflex,verifyInverse:true)
              else{return nil}
        return DuetIdea(source:option.source,candidateCount:count,plannedSeconds:plan.duration,uncovered:measured.uncovered,
                        expectedErrorMM:measured.initialErrorMM,usedCortex:signals.usedCortex,usedFly:signals.usedFly,features:measured.features)
    }

    #if DUET_QA
    /// Exact certified choices and their production preliminary ranking.
    /// All options are evaluated here for an independent random baseline.
    static func testScoredPool(seed:UInt64,regional:[Float],fly:Float?,map:LearnedArmMap,reflex:ArmReflex)->[(idea:DuetIdea,baseScore:Float,rankingFeatures:[Float])] {
        let signals=Signals(regional,fly),options=proposals(seed:seed,signals:signals,map:map,reflex:reflex)
        return options.compactMap{option in
            guard let idea=certify(option,count:options.count,signals:signals,map:map,reflex:reflex) else{return nil}
            return (idea,option.score,option.estimate.features)
        }
    }
    static func testPool(seed:UInt64,regional:[Float],fly:Float?,map:LearnedArmMap,reflex:ArmReflex)->[DuetIdea] {
        testScoredPool(seed:seed,regional:regional,fly:fly,map:map,reflex:reflex).map(\.idea)
    }
    #endif
}
