import Foundation
import simd

/// Predict *only* from prior measurements of one virtual fingertip.
/// No motion request, goal, phase, camera observation or other hand enters.
struct FingertipForecaster {
    typealias Point=SIMD3<Float>
    private typealias Weights=TipPredictionWeights
    struct Result {
        let delta100:Point
        let delta200:Point
    }
    private struct Entry { let stamp:Double;let point:Point }
    private var recent=[Entry]()
    private static let lags:[Double]=[1,2,4,6,9,12]
    private static let factors:[Float]=[120,60,60,40,40]
    static func valid(_ p:Point)->Bool{
        p.x.isFinite && p.y.isFinite && p.z.isFinite &&
        (-0.100...0.250).contains(p.x) && (-0.650...0.100).contains(p.y) && (0.020...0.580).contains(p.z)
    }
    mutating func reset(){recent.removeAll(keepingCapacity:true)}

    /// Use at most the last 0.2 s of observed *body time*. Tick cadence
    /// can vary, so locate the training lags by local cubic interpolation.
    /// A short backward extrapolation is allowed at the oldest end only.
    private func position(_ lag:Double,ago age:[Double])->Point?{
        let last=age.count-1
        guard last>=3 else{return nil}
        var below=0
        while below<last && age[below+1]<lag {below+=1}
        let lo=min(max(below-1,0),last-3)
        var p=SIMD3<Double>.zero,amplification=0.0
        for i in lo...lo+3 {
            if abs(age[i]-lag)<0.000002 {return recent[i].point}
            var w=1.0
            for j in lo...lo+3 where j != i {
                let d=age[i]-age[j]
                guard abs(d)>0.02 else{return nil}
                w *= (lag-age[j])/d
            }
            p += SIMD3<Double>(recent[i].point)*w
            amplification+=abs(w)
        }
        guard amplification.isFinite,amplification<=45 else{return nil}
        return Point(p)
    }
    mutating func observe(_ point:Point,at seconds:Double)->Result?{
        guard seconds.isFinite,seconds>=0,Self.valid(point) else{reset();return nil}
        if let prev=recent.first {
            let dt=seconds-prev.stamp
            if dt<0.002 || dt>0.090 || simd_distance(prev.point,point)>Float(dt)*2.5+0.001 {
                reset()
                if dt<=0 {return nil}
            }
        }
        recent.insert(Entry(stamp:seconds,point:point),at:0)
        while recent.count>17 || seconds-recent[recent.count-1].stamp>0.2000002 {recent.removeLast()}
        guard recent.count>=4,seconds-recent[recent.count-1].stamp>=0.1399998 else{return nil}
        let age=recent.map{(seconds-$0.stamp)*60}
        var input=[point],prev=Point.zero
        for (idx,lag) in Self.lags.enumerated(){
            guard let p=position(lag,ago:age) else{return nil}
            let velocity=(point-p)*Float(60/lag)
            if idx==0 {input.append(velocity)}
            else {input.append((prev-velocity)*Self.factors[idx-1])}
            prev=velocity
        }
        var hidden=Weights.b1
        for i in 0..<21 {
            let normalized=(input[i/3][i%3]-Weights.mu[i])/Weights.sd[i]
            let offset=i*48
            for j in 0..<48 {hidden[j]+=normalized*Weights.w1[offset+j]}
        }
        var correction=Weights.bias
        for j in 0..<48 {
            let u=hidden[j],activation=u/(1+expf(-max(-55,min(55,u))))
            for k in 0..<6 {correction[k]+=activation*Weights.out[j*6+k]}
        }
        let a=input[1]*0.1+Point(correction[0],correction[1],correction[2])
        let b=input[1]*0.2+Point(correction[3],correction[4],correction[5])
        guard simd_length(a)<=0.16,simd_length(b)<=0.30 else{return nil}
        return .init(delta100:a,delta200:b)
    }
}
