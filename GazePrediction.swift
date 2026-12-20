import Foundation

/// A prediction is neither a percept nor a movement command. Persist nothing.
struct GazePrediction {
    let direction:Float,confidence:Float
    init(){direction=0;confidence=0}
    init(_ report:AnticipationReport){
        confidence=report.confidence.isFinite ? limit(report.confidence,0,1):0
        direction=report.kind==1 ? -1:report.kind==2 ? 1:0
    }
    func bias(age:Float)->Float {
        guard confidence>=0.45,age>=0,age<0.34 else{return 0}
        let decay=1-ease((age-0.15)/0.19)
        return 0.06*confidence*direction*decay
    }
}

/// End-to-end software replay through the production worker and Swift bridge.
/// Each prediction is read before the next stimulus is delivered. The numbers
/// reported here measure a repeated synthetic sequence, never live perception.
enum ForecastDiagnostics {
    static func verify(_ check:(Bool,String)->Void){
        let brain=RegionalWorker()
        guard brain.setup(48640,4379) else{check(false,"prediction test network initialized");return}
        let order:[UInt32]=[1,2,1,3,0]
        var previous=AnticipationReport(),eligible=0,correct=0,expected=0,nonzero=0
        var directionCorrect=0
        var greatest:Float=0
        for cycle in 0..<15 {
            for label in order {
                let p=GazePrediction(previous)
                let bias=p.bias(age:0.05)
                if cycle>=6 {
                    expected+=1
                    if previous.confidence>=0.45 {
                        eligible+=1
                        if previous.kind==label {correct+=1}
                    }
                    greatest=max(greatest,abs(bias))
                    if bias != 0 {
                        nonzero+=1
                        if (bias>0 && label==2) || (bias<0 && label==1) {directionCorrect+=1}
                    }
                }
                var input=CortexInput()
                let intensity=0.92+0.055*sin(Float(cycle))
                if label==1 {input.visualL=intensity}
                if label==2 {input.visualR=intensity}
                if label==3 {input.sound=intensity}
                var packets=0
                for _ in 0..<10 {
                    let sample=brain.solve(input,17,display:false)
                    if sample.complete {previous=sample.forecast;packets+=1}
                }
                if packets != 1 {check(false,"prediction timestep count");return}
            }
        }
        print("Context prediction",correct,"correct of",eligible,"strong in",expected,"eligible windows, gaze",directionCorrect,"correct of",nonzero,"peak",greatest)
        check(eligible>=8 && correct>=eligible-1,"predict an independent repeated pattern from 95 regional activities")
        check(nonzero>=3 && nonzero==directionCorrect && greatest<=0.0601,"only small, correctly directed predictive gaze in this replay")
        let gap=brain.solve(CortexInput(),10,display:false,continuous:false)
        check(!gap.complete && gap.forecast.confidence==0 && GazePrediction(previous).bias(age:0.4)==0,"discard stale expectations on a gap")
        brain.reset()
        var sample=RegionalWorker.Packet()
        for _ in 0..<10 {sample=brain.solve(CortexInput(),17,display:false)}
        check(sample.complete && sample.forecast.confidence==0,"reinitializing the brain erases short-term associations")
    }
}
