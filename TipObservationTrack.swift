import Foundation
import simd

/// A prediction is immutable once made. We fill only actual100/actual200,
/// and only after receiving a sample at or beyond the corresponding time.
struct TipObservationTrack {
    typealias Point=SIMD3<Float>
    private var predictor=FingertipForecaster()
    private(set) var frames=[TipForecastFrame]()
    private var short=0,long=0
    private var continuous=true
    struct Error {
        var n=0
        var square=0.0
        var rms:Double? {n>0 ? sqrt(square/Double(n)):nil}
        mutating func add(_ expected:Point,_ actual:Point) {
            let distance=Double(simd_distance(expected,actual))*1000
            guard distance.isFinite else{return}
            n+=1;square+=distance*distance
        }
        static func + (a:Error,b:Error)->Error{
            .init(n:a.n+b.n,square:a.square+b.square)
        }
    }
    private(set) var at100=Error(),at200=Error()
    mutating func interrupt(){
        short=frames.count;long=short;continuous=false
        predictor.reset()
    }
    mutating func ingest(_ p:Point,seconds t:Double){
        guard frames.count<2300,t.isFinite,t>=0,FingertipForecaster.valid(p) else{interrupt();return}
        if let prev=frames.last {
            let step=t-prev.time
            guard step>=0.002 else{interrupt();return}
            if step>0.09 || simd_distance(prev.position,p)>Float(step)*2.5+0.001 {interrupt()}
            if continuous {
                // Interpolate at the *requested time*, never at the tick
                // after the deadline. Bracketed by two actual skeletons.
                func actual(_ stamp:Double)->Point {
                    let f=Float(max(0,min(1,(stamp-prev.time)/step)))
                    return prev.position+(p-prev.position)*f
                }
                while short<frames.count && frames[short].time+0.1<=t {
                    let due=frames[short].time+0.1
                    if let g=frames[short].guess100,due>=prev.time {
                        let a=actual(due)
                        frames[short].actual100=a;at100.add(g,a)
                    }
                    short+=1
                }
                while long<frames.count && frames[long].time+0.2<=t {
                    let due=frames[long].time+0.2
                    if let g=frames[long].guess200,due>=prev.time {
                        let a=actual(due)
                        frames[long].actual200=a;at200.add(g,a)
                    }
                    long+=1
                }
            }
        }
        let result=predictor.observe(p,at:t)
        frames.append(.init(time:t,position:p,guess100:result.map{p+$0.delta100},guess200:result.map{p+$0.delta200}))
        continuous=true
    }
}
