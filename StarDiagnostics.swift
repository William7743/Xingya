import Foundation
import SceneKit

enum StarDiagnostics {
    static func verify(_ host:Companion,_ check:(String,Bool)->Void)->Int {
        let pet=host.pet!
        var t=pet.lastTick,frames=0
        func advance(_ n:Int){
            for _ in 0..<n {autoreleasepool{t+=1/60;pet.tick(at:t);frames+=1}}
        }
        func command(_ text:String)->Bool {host.acceptWords(text,fromEar:false,fast:"")}
        host.freeze();advance(50)
        check("one Hanzi via indexed centerlines",HanziAtlas.shared?.count==9574 && HanziAtlas.shared?.strokes("星")?.count==9 && HanziAtlas.shared?.strokes("星芽")==nil)
        check("reject negation, uncertain and multi-step pen requests",["请不要画爱心","Don't draw a star","draw a circle?","用左手在空中画爱心再拔剑"].allSatisfy{StarRequest.parse($0)==nil})
        check("numeric trace decoding rejects non-movement content",TraceWire("@trace 2 64")==nil && TraceWire("@trace 1 0;")==nil && StarRequest.parse("用右手在空中写个星字")?.wire=="@trace 0 26143")
        let start=host.revision
        let ambiguous=host.acceptWords("画一个爱心",fromEar:true,fast:"画一个圆圈")
        check("different spoken shapes cause no motion",ambiguous && host.revision==start && !pet.reach.engaged)
        var bench=[Double]()
        func trace(_ prompt:String,_ strokes:Int,_ hand:LiveReachHand,_ adaptive:Bool) {
            let began=ProcessInfo.processInfo.systemUptime
            guard command(prompt),let work=pet.reach.art else{check("create pen "+prompt,false);return}
            let ms=(ProcessInfo.processInfo.systemUptime-began)*1000
            work.usePrediction=adaptive
            var maxDots=0,maxStrokes=0,lifts=0,peakSpeed:Float=0,velocity:Float=0
            var last:V?,peakAccel:Float=0,maxDepth:Float=0,allFinite=true
            for _ in 0..<3000 {
                advance(1)
                guard !work.finished else{break}
                let hand=pet.reach.arm
                if hand.following {
                    let p=hand.reached
                    if let old=last {
                        let speed=simd_distance(p,old)*60
                        peakSpeed=max(peakSpeed,speed);peakAccel=max(peakAccel,abs(speed-velocity)*60);velocity=speed
                    }
                    last=p
                    if work.currentStroke==nil && work.inkSamples>0 && work.time<work.duration {
                        lifts+=1;maxDepth=max(maxDepth,0.37-p.z)
                    }
                    allFinite=allFinite && p.x.isFinite && p.y.isFinite && p.z.isFinite
                }
                maxDots=max(maxDots,pet.reach.ink.pointCount)
                maxStrokes=max(maxStrokes,pet.reach.ink.strokeCount)
            }
            print("AIR",prompt,"preview",adaptive,"creation_ms",ms,"stroke_count",work.strokes,"ink_contours",maxStrokes,"samples",work.inkSamples,"dots",maxDots,"rms_mm",work.rmsMM,"peak_mm",work.peakError,"lift_samples",lifts,"lift_mm",maxDepth*1000,"speed",peakSpeed,"delta_speed_per_sec",peakAccel)
            check("actual tip trajectory "+prompt,allFinite && work.rmsMM<21 && maxDots>48 && work.side==hand && peakSpeed<1.60)
            if adaptive {
                check("all strokes independent "+prompt,maxStrokes==strokes && work.strokes==strokes && (strokes==1 || (lifts>8 && maxDepth>0.014)))
                check("accurate trace "+prompt,work.rmsMM<7.0)
            }
            check("automatic fade and arm release "+prompt,work.finished && !pet.reach.engaged && pet.reach.ink.pointCount==0)
            bench.append(work.rmsMM)
            advance(20)
        }
        trace("用右手在空中写个星字",9,.right,true)
        trace("draw a heart with your left hand",1,.left,false)
        trace("draw a heart with your left hand",1,.left,true)
        if bench.count==3 {check("bounded tip anticipation beats raw trajectory playback",bench[2]<bench[1]*0.67)}
        trace("用左手在空中写个翼字",17,.left,true)
        trace("用右手在空中写个鬮字",27,.right,true)
        host.strokes.accept(StrokeChecks.wave(index:1))
        check("fit a new path without triggering the hand",host.strokes.book.preview?.isValid==true && !pet.reach.engaged)
        trace("用右手画我教你的图案",1,.right,true)
        trace("Draw what I taught you with your left hand",1,.left,true)
        host.strokes.close()
        check("fresh star stroke",command("用右手画一个五角星") && pet.reach.art != nil)
        advance(93)
        check("the pen stops on command",command("停笔") && pet.reach.art==nil && pet.reach.ink.pointCount==0)
        advance(155)
        check("no motion after cancelled trace",!pet.reach.engaged && pet.live==nil)
        if host.acceptRelay("@trace 0 65"),pet.reach.art != nil {
            advance(115);let next=command("挥左手")
            check("manual gesture supersedes glowing ink",next && pet.reach.art==nil && pet.reach.ink.pointCount==0 && pet.live != nil)
        }else{check("Latin outline available",false)}
        host.freeze();advance(120)
        // Two actual regional solves, fixed initialization and known synthetic
        // inputs. No camera, microphone, screen or default model is involved.
        let net=RegionalWorker()
        if net.setup(24320) {
            var input=CortexInput();input.sound=1;input.visualL=0.8
            let a=net.solve(input,22,display:false)
            input.sound=0;input.visualL=0;input.visualR=0.96;input.social=1
            let b=net.solve(input,22,display:false)
            func pattern(_ p:RegionalWorker.Packet)->NeuralOrnament? {NeuralOrnament(rates:p.rates,drive:NeuralDrive(p),flyDirection:0.0,wingDifference:0)}
            if let A=pattern(a),let B=pattern(b),let A2=pattern(a),let recipe=AirPen(strokes:[A.path]) {
                let difference=zip(A.path,B.path).map{simd_distance($0.0,$0.1)}.max() ?? 0
                print("AIR neural",a.rates.count,b.rates.count,"lobes",A.petals,B.petals,"divergence",difference)
                check("simulated rates deterministically form distinct paths",a.rates.count==95 && b.rates.count==95 && A.path==A2.path && difference>0.01 && recipe.strokeCount==1)
                pet.reach.draw(recipe,hand:.left,title:"星纹")
                let active=pet.reach.art
                for _ in 0..<1420 {advance(1);if !pet.reach.engaged {break}}
                check("neural pattern traced by physical finger",(active?.inkSamples ?? 0)>100 && (active?.rmsMM ?? 99)<8 && !pet.reach.engaged)
            }else{check("derive a drawable pattern from two real network solves",false)}
        }else{check("construct regional network for painting",false)}
        check("pen tests stayed local",!host.sight.enabled && !host.ear.active && host.brain.process==nil && !host.talk.active)
        return frames
    }
}
