import Foundation
import simd

struct ArmExplorationSample {
    let angles:SIMD4<Float>      // four bounded, normalized actuator coordinates
    let tip:SIMD3<Float>         // actual measured, shoulder-relative meters
    let safe:Bool                // measured skeletal clearance of explored pose
}

/// A learned workspace coordinate system. Positive x is the anatomical arm's
/// own side, y up, z forward. The caller converts through the actual scapula.
struct ArmWorkspace:Codable {
    let center:SIMD3<Float>
    let half:SIMD3<Float>
    func point(_ normalized:SIMD3<Float>)->SIMD3<Float> {center+half*normalized}
    func normalized(_ point:SIMD3<Float>)->SIMD3<Float> {(point-center)/half}
    var isValid:Bool {(0..<3).allSatisfy{center[$0].isFinite && abs(center[$0])<=1 && half[$0].isFinite && (0.01...0.35).contains(half[$0])}}
    func contains(_ p:SIMD3<Float>)->Bool {let n=normalized(p);return (0..<3).allSatisfy{n[$0].isFinite && abs(n[$0])<=1.0001}}
}

/// Data-driven forward model plus fixed-random-feature single-hidden-layer
/// neural inverse seed. Only observed poses enter fitting; no kinematic target
/// solver, bone-length equation, or recorded pose lookup enters prediction.
struct LearnedArmMap:Codable {
    private static let version=1
    private static let k=81
    private static let h=40
    private static let featureCount=h+4
    private let schema:Int
    let workspace:ArmWorkspace
    private let forwardWeights:[SIMD3<Float>]
    private let inverseWeights:[SIMD4<Float>]
    private let halfAngles:SIMD4<Float>
    let trainingCount:Int
    let inverseCount:Int

    struct Result {
        let angles:SIMD4<Float>
        let estimated:SIMD3<Float>
        let error:Float          // meters, model residual, not a measured score
        let iterations:Int
    }
    var parameterCount:Int {Self.k*3+Self.featureCount*4}
    var trainedHalfRange:SIMD4<Float> {halfAngles}
    var isValid:Bool {
        schema==Self.version && workspace.isValid && (81...20000).contains(trainingCount) && (24...trainingCount).contains(inverseCount) &&
        forwardWeights.count==Self.k && inverseWeights.count==Self.featureCount &&
        (0..<4).allSatisfy{halfAngles[$0].isFinite && (0.05...1.5).contains(halfAngles[$0])} &&
        forwardWeights.allSatisfy{p in (0..<3).allSatisfy{p[$0].isFinite && abs(p[$0])<=10}} &&
        inverseWeights.allSatisfy{p in (0..<4).allSatisfy{p[$0].isFinite && abs(p[$0])<=100}}
    }
    private init(workspace:ArmWorkspace,forward:[SIMD3<Float>],inverse:[SIMD4<Float>],halfAngles:SIMD4<Float>,trainingCount:Int,inverseCount:Int){
        self.schema=Self.version;self.workspace=workspace;self.forwardWeights=forward;self.inverseWeights=inverse
        self.halfAngles=halfAngles;self.trainingCount=trainingCount;self.inverseCount=inverseCount
    }
    static func fit(_ samples:[ArmExplorationSample],workspace:ArmWorkspace,halfAngles:SIMD4<Float>)->LearnedArmMap? {
        guard workspace.isValid,samples.count>=81,samples.count<=20000,
              (0..<4).allSatisfy({ halfAngles[$0].isFinite && (0.05...1.5).contains(halfAngles[$0]) }),
              samples.allSatisfy({s in (0..<4).allSatisfy{s.angles[$0].isFinite && abs(s.angles[$0])<=1.0001} && (0..<3).allSatisfy{s.tip[$0].isFinite && abs(s.tip[$0])<1.0}}) else{return nil}
        let forward=Ridge(size:Self.k)
        let inverse=Ridge(size:Self.featureCount)
        var count=0
        for s in samples {
            let phi=features(s.angles,halfAngles).map(Double.init)
            forward.add(phi,SIMD4(Double(s.tip.x),Double(s.tip.y),Double(s.tip.z),0))
            let n=workspace.normalized(s.tip)
            if s.safe && (0..<3).allSatisfy({abs(n[$0])<2.0}) {
                inverse.add(neuralFeatures(n).map(Double.init),SIMD4(Double(s.angles.x),Double(s.angles.y),Double(s.angles.z),Double(s.angles.w)))
                count+=1
            }
        }
        guard count>=24,let fw=forward.solve(ridge:0.0002),let iw=inverse.solve(ridge:0.025) else{return nil}
        let model=LearnedArmMap(workspace:workspace,forward:fw.map{SIMD3<Float>(Float($0.x),Float($0.y),Float($0.z))},
             inverse:iw.map{SIMD4<Float>(Float($0.x),Float($0.y),Float($0.z),Float($0.w))},
             halfAngles:halfAngles,trainingCount:samples.count,inverseCount:count)
        return model.isValid ? model:nil
    }
    private static func basis(_ q:Float,_ half:Float)->(SIMD3<Float>,SIMD3<Float>) {
        let x=half*q,denSin=sin(half),denCos=max(1e-5,1-cos(half))
        // Generic orthogonal-ish trigonometric features. Their coefficients
        // are unknown until motor exploration supplies actual endpoints.
        let even=(1-cos(x))/denCos-0.34
        return (SIMD3(1,sin(x)/denSin,1.4*even),SIMD3(0,half*cos(x)/denSin,1.4*half*sin(x)/denCos))
    }
    private static func features(_ q:SIMD4<Float>,_ half:SIMD4<Float>)->[Float] {
        let a=basis(q.x,half.x).0,b=basis(q.y,half.y).0,c=basis(q.z,half.z).0,d=basis(q.w,half.w).0
        var out=[Float]();out.reserveCapacity(k)
        for i in 0..<3 {for j in 0..<3 {for m in 0..<3 {for n in 0..<3 {out.append(a[i]*b[j]*c[m]*d[n])}}}}
        return out
    }
    private static let hidden:[SIMD4<Float>] = {
        // 40 fixed random nonlinear hidden units, no hand-shape or target
        // knowledge. Only their output projection is trained from feedback.
        var state:UInt64=0x8c1ba731d027ef19
        func f()->Float {state=state &* 6364136223846793005 &+ 1442695040888963407;return Float(state>>40)/Float(1<<24)*2-1}
        return (0..<Self.h).map{_ in SIMD4(f()*1.8,f()*1.8,f()*1.8,f()*1.4)}
    }()
    private static func neuralFeatures(_ p:SIMD3<Float>)->[Float] {
        let n=simd_clamp(p,SIMD3(repeating:-2.5),SIMD3(repeating:2.5)),x=SIMD4(n,1)
        var out:[Float]=[1,n.x,n.y,n.z]
        out.reserveCapacity(featureCount)
        for w in hidden {out.append(tanh(simd_dot(w,x)))}
        return out
    }
    func seed(_ target:SIMD3<Float>)->SIMD4<Float> {
        guard target.x.isFinite,target.y.isFinite,target.z.isFinite,inverseWeights.count==Self.featureCount else{return .zero}
        let x=Self.neuralFeatures(workspace.normalized(target))
        var q=SIMD4<Float>.zero
        for i in 0..<x.count{q+=x[i]*inverseWeights[i]}
        return simd_clamp(q,SIMD4(repeating:-1),SIMD4(repeating:1))
    }
    func forward(_ q:SIMD4<Float>)->SIMD3<Float> {
        guard forwardWeights.count==Self.k,(0..<4).allSatisfy({q[$0].isFinite}) else{return .zero}
        let x=Self.features(q,halfAngles)
        var p=SIMD3<Float>.zero
        for i in 0..<x.count {p+=x[i]*forwardWeights[i]}
        return p
    }
    private func evaluate(_ q:SIMD4<Float>)->(SIMD3<Float>,[SIMD3<Float>]) {
        let (a,da)=Self.basis(q.x,halfAngles.x),(b,db)=Self.basis(q.y,halfAngles.y)
        let (c,dc)=Self.basis(q.z,halfAngles.z),(d,dd)=Self.basis(q.w,halfAngles.w)
        var p=SIMD3<Float>.zero,derivatives=Array(repeating:SIMD3<Float>.zero,count:4)
        var index=0
        for i in 0..<3 {for j in 0..<3 {for k in 0..<3 {for l in 0..<3 {
            let w=forwardWeights[index];index+=1
            p+=w*(a[i]*b[j]*c[k]*d[l])
            derivatives[0]+=w*(da[i]*b[j]*c[k]*d[l]);derivatives[1]+=w*(a[i]*db[j]*c[k]*d[l])
            derivatives[2]+=w*(a[i]*b[j]*dc[k]*d[l]);derivatives[3]+=w*(a[i]*b[j]*c[k]*dd[l])
        }}}}
        return (p,derivatives)
    }
    /// Limited least-squares refinement using only the learned forward-model
    /// Jacobian. A previous commanded angle is a useful continuity seed.
    func inverse(_ target:SIMD3<Float>,starting previous:SIMD4<Float>?=nil,neuralSeed:Bool=true,maxIterations:Int=18)->Result? {
        guard target.x.isFinite,target.y.isFinite,target.z.isFinite,forwardWeights.count==Self.k,
              previous.map({ q in (0..<4).allSatisfy{q[$0].isFinite} }) ?? true else{return nil}
        var q=previous ?? (neuralSeed ? seed(target):.zero)
        q=simd_clamp(q,SIMD4(repeating:-1),SIMD4(repeating:1))
        var p=forward(q),err=simd_length(target-p),used=0
        for iter in 0..<max(1,min(40,maxIterations)) {
            if err<0.0005{break}
            let (value,j)=evaluate(q),r=target-value
            var m=simd_float3x3(diagonal:SIMD3(repeating:0.00018))
            for v in j{m.columns.0+=v*v.x;m.columns.1+=v*v.y;m.columns.2+=v*v.z}
            let force=m.inverse*r
            var delta=SIMD4(simd_dot(j[0],force),simd_dot(j[1],force),simd_dot(j[2],force),simd_dot(j[3],force))
            guard (0..<4).allSatisfy({delta[$0].isFinite}) else{break}
            delta*=min(1,0.50/max(1e-6,simd_length(delta)))
            var improved=false
            for step:Float in [1,0.5,0.25,0.125] {
                let proposed=simd_clamp(q+step*delta,SIMD4(repeating:-1),SIMD4(repeating:1))
                let value=forward(proposed),error=simd_length(target-value)
                if error<err-0.000001 {q=proposed;p=value;err=error;improved=true;break}
            }
            used=iter+1
            if !improved{break}
        }
        guard err.isFinite else{return nil}
        return Result(angles:q,estimated:p,error:err,iterations:used)
    }

    private final class Ridge {
        let size:Int
        var gram:[Double],rhs:[SIMD4<Double>]
        init(size:Int){self.size=size;gram=Array(repeating:0,count:size*size);rhs=Array(repeating:.zero,count:size)}
        func add(_ x:[Double],_ y:SIMD4<Double>){
            for i in 0..<size{
                rhs[i]+=x[i]*y
                for j in 0...i {gram[i*size+j]+=x[i]*x[j]}
            }
        }
        func solve(ridge:Double)->[SIMD4<Double>]? {
            var l=Array(repeating:0.0,count:size*size)
            for i in 0..<size{for j in 0...i{
                var a=gram[i*size+j]+(i==j ? ridge:0)
                for k in 0..<j {a-=l[i*size+k]*l[j*size+k]}
                if i==j{guard a>1e-12,a.isFinite else{return nil};l[i*size+j]=sqrt(a)}
                else{l[i*size+j]=a/l[j*size+j]}
            }}
            var y=rhs
            for i in 0..<size{
                for j in 0..<i {y[i]-=l[i*size+j]*y[j]};y[i]/=l[i*size+i]
            }
            for i in (0..<size).reversed(){
                for j in (i+1)..<size {y[i]-=l[j*size+i]*y[j]};y[i]/=l[i*size+i]
            }
            return y
        }
    }
}
