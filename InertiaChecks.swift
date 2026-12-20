import AppKit

enum InertiaChecks {
    static func verify(_ app:Companion,_ test:(Bool,String)->Void,_ snap:(NSView,String)->Void){
        precondition(app.pet.testing && app.isStartup)
        let guide=app.starCoach,pet=app.pet!,room=guide.view()
        app.freeze();guide.clearBoth();pet.wandering=false;pet.nap=false;pet.over=false
        var t=now();pet.lastTick=t
        func tell(_ text:String,_ spoken:Bool=false)->Bool{
            app.acceptWords(text,fromEar:spoken,fast:spoken ? text:"",nativeFinal:spoken)
        }
        func draw(_ name:String){
            if CommandLine.arguments.contains("--review-images"){
                RunLoop.main.run(until:Date().addingTimeInterval(0.06))
                snap(room.reviewView,name)
            }
        }
        func advance(_ rate:Double){
            autoreleasepool {t += G(1/rate);pet.tick(at:t)}
        }
        func flight(_ rate:Double,_ name:String){
            let deadline=ProcessInfo.processInfo.systemUptime+20
            while guide.preparing && ProcessInfo.processInfo.systemUptime<deadline {
                RunLoop.main.run(until:Date().addingTimeInterval(0.016))
            }
            guard let play=guide.flight else{test(false,"started star trial "+name);return}
            let mode=guide.course.inertia
            guide.handle(.inertia(!mode))
            test(guide.course.inertia==mode && guide.flight===play,"mode is locked during the active stroke "+name)
            var ticks=0,picture=false
            while guide.engaged && ticks<3500 {
                advance(rate);ticks+=1
                if !picture && guide.course.attempts>=6 && name=="new" {
                    draw("inertia-progress");picture=true
                }
            }
            print("INERTIA",name,rate,"frames",ticks,"gestures",guide.course.attempts,"count",guide.course.mind.learned,"shifts",guide.course.mind.resets,"gap",guide.course.distance)
            test(!guide.engaged && play.successful && guide.course.reached && guide.course.distance<=StarCourse.tolerance && guide.course.attempts<=StarCourse.budget,"reach a target with the full body and mode "+name)
        }
        test(!guide.course.inertia && tell("开启惯性星风",true) && !guide.course.inertia,"speech alone cannot silently switch star physics")
        test(tell("把星星推到右上角"),"choose a baseline before enabling short-term inertia")
        flight(30,"control")
        let base=guide.course,original=guide.state
        test(tell("开启惯性星风") && guide.course.inertia && guide.state.inertia && guide.hasOtherExperience && guide.course.mind.learned==0,"switching rotates to a separate model with no transferred state")
        test(tell("把星星送到左下角"),"choose an inertial destination")
        flight(30,"new")
        let first=guide.course
        test(tell("上一笔有影响吗") && app.transcript.string.contains("五种预测方法"),"explain model weight from the real temporal winner")
        print("INERTIA evidence",guide.timeExplanation(false))
        guide.handle(.inertia(false))
        test(!guide.state.inertia && guide.course.star==base.star && guide.course.trail==base.trail && guide.course.mind.learned==base.mind.learned && guide.state.notice != original.notice,"restore ordinary map, exact sequence and learning history")
        guide.handle(.inertia(true))
        test(guide.state.inertia && guide.course.star==first.star && guide.course.trail==first.trail && guide.course.mind.learned==first.mind.learned,"resume the temporal model and position after a return trip")
        test(tell("把星星推到右边"),"request a second inertial goal")
        flight(24,"transfer")
        test(guide.course.mind.learned>first.mind.learned && guide.course.totalGoals==2,"inertial experience generalizes across hands and targets")
        let seen=guide.course.mind.learned
        test(tell("换星风") && guide.course.mind.learned==seen && tell("送星星回家"),"environment changes without revealing the answer")
        flight(40,"changed")
        test(guide.course.inertia && guide.lastChange && guide.course.mind.resets>0,"compare a fresh observation before resetting the time-dependent effect model")
        draw("inertia-finish")
        test(app.experience.last?.kind == .inertia && app.experience.last?.changed==true &&
             tell("你最近练了什么") && app.transcript.string.contains("预测接连偏了"),"remember an unexpected shift rather than inventing a success")
        test(tell("你接下来想做什么") && app.transcript.string.contains("我想换只手，换个目标"),"recent uncertainty steers her proposal toward revisiting the star wind")
        let memory=guide.course.mind.learned,point=guide.course.star
        _=tell("送星星回家")
        for _ in 0..<21 {advance(30)}
        app.freeze()
        test(!guide.engaged && guide.course.mind.learned==memory && guide.course.star==point,"aborted stroke leaves both history and star unchanged")
        _=tell("清空星风经验")
        test(guide.course.inertia && guide.state.inertia && guide.course.mind.learned==0 && guide.hasOtherExperience,"clear only the current inertia session")
        test(tell("use ordinary star wind") && !guide.course.inertia && guide.course.star==base.star && guide.course.mind.learned==base.mind.learned,"the ordinary control is unaffected by a separate reset")
        guide.clearBoth()
        test(app.experience.list.allSatisfy{!$0.kind.starLike},"clearing star wind removes its episodic summaries")
        test(!guide.hasOtherExperience && !guide.course.inertia && guide.course.mind.learned==0,"full reset discards both session memories")
        app.freeze();guide.hide();_=app.armLesson.forget()
    }
}
