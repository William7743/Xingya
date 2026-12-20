import AppKit
import simd

enum ForesightChecks {
    static func temporal(_ test:(Bool,String)->Void) {
        var a=TipObservationTrack()
        let point=SIMD3<Float>(0.05,-0.13,0.46)
        func sample(_ t:Double)->SIMD3<Float> {point+SIMD3<Float>(0.07,-0.12,0.025)*Float(t)}
        for i in 0...12 {let t=Double(i)/60;a.ingest(sample(t),seconds:t)}
        let origin=a.frames.count-1
        guard let g=a.frames.last?.guess100,let h=a.frames.last?.guess200 else{test(false,"initialized frame produces predictions");return}
        test(a.frames[origin].actual100==nil && a.frames[origin].actual200==nil,"future measurements absent at commitment")
        func step(_ t:Double){a.ingest(sample(t),seconds:t)}
        step(0.25);step(0.2992)
        test(a.frames[origin].actual100==nil,"no check on a sensor sample even slightly early")
        step(0.31)
        test(a.frames[origin].actual100.map{simd_distance($0,sample(0.30))<0.000001}==true &&
             a.frames[origin].actual200==nil && a.frames[origin].guess100==g && a.frames[origin].guess200==h,
             "interpolation uses only the two arrived measurements bracketing 100 ms")
        step(0.36);step(0.42)
        test(a.frames[origin].actual200.map{simd_distance($0,sample(0.40))<0.000001}==true &&
             a.frames[origin].guess100==g && a.frames[origin].guess200==h,
             "committed guesses do not change as the second measurement arrives")
        let old=a.frames.count-1,history=a.at100.n
        step(0.68);step(0.71)
        test(a.frames[old].actual100==nil && a.frames.last?.guess100==nil && a.at100.n==history,
             "discontinuity drops outstanding endpoints and requires fresh history")
        let k=a.frames.count
        a.ingest(point,seconds:0.68);a.ingest(point,seconds:Double.infinity)
        a.ingest(SIMD3<Float>(.nan,0,0),seconds:0.73)
        test(a.frames.count==k,"invalid points and decreasing time cannot overwrite prior measurements")
        test(["你能预测下个股价吗","给我看看指尖预判然后发邮件","正在研究预测","!打开指尖预判","打开指尖预判？","你预判准了吗，然后拔剑挥砍","when will it rain"].allSatisfy{
            ForesightCoach.Request.parse($0)==nil
        },"ordinary chat, compound work and unrelated predictions stay outside the local forecast")
    }
    static func verified(_ app:Companion,_ test:(Bool,String)->Void,_ snap:(NSView,String)->Void,_ name:String,left:Bool,right:Bool,photo:Bool=false){
        let f=app.foresight,s=f.state
        test(!s.live && !s.left.isEmpty==left && !s.right.isEmpty==right,"selected anatomical hand streams only "+name)
        let streams=[s.left,s.right].filter{!$0.isEmpty}
        var correct=true
        for frames in streams {
            let now=frames.last!.time
            for (i,frame) in frames.enumerated(){
                if i>0 && frames[i-1].time>=frame.time {correct=false}
                if frame.actual100 != nil && (frame.guess100==nil || frame.time+0.1>now) {correct=false}
                if frame.actual200 != nil && (frame.guess200==nil || frame.time+0.2>now) {correct=false}
            }
        }
        test(correct && f.short.n>10 && f.long.n>10 && f.short.n>=f.long.n &&
             (f.short.rms ?? -1)>=0 && (f.long.rms ?? -1)>=0,"checks only matured predictions "+name)
        print("FINGERTIP",name,"left",s.left.count,"right",s.right.count,
              "n100",f.short.n,"mm100",f.short.rms ?? -1,"n200",f.long.n,"mm200",f.long.rms ?? -1)
        guard photo else{return}
        let before=app.revision,count=app.brain.history.count
        let numbers=(f.short.n,f.long.n)
        let q="刚才你预判准了吗"
        let first=app.transcript.string.count
        test(app.acceptWords(q,fromEar:false,fast:"") &&
             String(app.transcript.string.dropFirst(first)).contains(f.report(false)) && f.report(false).contains("100 毫秒"),
             "Chinese explanation uses this path's actual errors")
        let en="How accurate was your fingertip prediction?"
        test(app.acceptWords(en,fromEar:true,fast:en,nativeFinal:true) && app.transcript.string.contains(f.report(true)),
             "independently confirmed English replaces no movement record")
        let open="打开指尖预判"
        test(app.acceptWords(open,fromEar:false,fast:"") && app.revision==before && app.brain.history.count==count &&
             app.brain.process==nil && !app.ear.active && !app.sight.enabled && !f.visible &&
             f.short.n==numbers.0 && f.long.n==numbers.1,"opening the offline forecast has no actuator, model or sensor side effects")
        if CommandLine.arguments.contains("--review-images") {
            RunLoop.main.run(until:Date().addingTimeInterval(0.16))
            snap(f.view().reviewView,"foresight-"+name)
        }
    }
}
