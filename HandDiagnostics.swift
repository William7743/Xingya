import Cocoa
import Vision
/// Synthetic planar test poses. No camera is started by this diagnostic.
enum HandDiagnostics {
    typealias J=VNHumanHandPoseObservation.JointName
    static func gesture(_ seed:Int,folded:Bool=false)->GestureCode? {
        let names:[[J]]=[
            [.thumbCMC,.thumbMP,.thumbIP,.thumbTip],
            [.indexMCP,.indexPIP,.indexDIP,.indexTip],
            [.middleMCP,.middlePIP,.middleDIP,.middleTip],
            [.ringMCP,.ringPIP,.ringDIP,.ringTip],
            [.littleMCP,.littlePIP,.littleDIP,.littleTip]]
        let x:[Double]=[0.43,0.37,0.11,-0.14,-0.34],y:[Double]=[0.29,0.87,1,0.93,0.79]
        let fan:[Double]=[1.02,0.21,0.02,-0.13,-0.34]
        let length=[[0.32,0.25,0.19],[0.43,0.28,0.2],[0.48,0.31,0.21],[0.43,0.29,0.20],[0.33,0.23,0.18]]
        let angle=Double(seed)*0.07,scale=0.13+Double(seed%6)*0.008
        var points=[J:VisionHandPoint]()
        func add(_ name:J,_ a:Double,_ b:Double) {
            let l=(seed%2==0 ? a:-a)*scale,r=b*scale
            let p=CGPoint(x:0.47+l*cos(angle)-r*sin(angle),y:0.36+l*sin(angle)+r*cos(angle))
            points[name]=VisionHandPoint(point:p,confidence:0.93)
        }
        add(.wrist,0,0)
        for i in 0..<5 {
            var a=x[i],b=y[i]
            add(names[i][0],a,b)
            let curl:[Double]=i==0 ? [-0.35,-1.95,-2.45]:[0.06,1.57,2.60]
            for j in 0..<3 {
                let f=fan[i]+(folded ? curl[j]:0)+0.013*sin(Double(seed+i+j))
                a+=sin(f)*length[i][j];b+=cos(f)*length[i][j];add(names[i][j+1],a,b)
            }
        }
        return GestureCode.read(points)
    }
    static func verify(_ app:Companion,_ learned:AutonomousMind,_ url:URL,_ check:(Bool,String)->Void){
        guard let pose=gesture(0),let other=gesture(1,folded:true) else{check(false,"synthetic hands");return}
        let tutor=app.signals,library=app.repertoire
        let t=Double(now())+5
        var n=0
        func feed(_ code:GestureCode?,_ i:Int,_ count:Int=1)->HandSignals.Event{
            let stamp=t+Double(i)*0.72
            let result=tutor.ingest(code,hands:count,stamp:stamp,time:stamp+0.12,book:library.items)
            if case .replay=result {n+=1}
            return result
        }
        tutor.begin("星光礼",now:t)
        for _ in 0...8 {_=feed(pose,1)}
        check(tutor.teaching && library.find("星光礼")?.signal==nil,"duplicate camera frames cannot train a gesture")
        _=feed(pose,2,2)
        for i in 3...5 {_=feed(gesture(i),i)}
        check(tutor.teaching,"two hands invalidate partial examples")
        guard case .learned(let name,let unit)=feed(gesture(6),6) else{check(false,"learned four observations");tutor.reset();return}
        check(library.attach(unit,to:name) && Repertoire(file:url).find(name)?.signal==unit,"gesture stored only as a numeric unit")
        check(!library.attach(unit,to:"starlight"),"conflicting trigger cannot overwrite another movement")
        for i in 7...11 {_=feed(pose,i)}
        check(n==0,"training does not immediately execute the action")
        _=feed(nil,12,0);_=feed(nil,13,0)
        for i in 14...19 {_=feed(other,i)}
        _=feed(pose,20)
        check(n==0,"unknown and single matching sample do not trigger")
        app.pet.halt()
        if case .replay(let key)=feed(gesture(7),21),let item=library.find(key) {
            check(learned.react(to:item,at:G(t+15.2)) && app.pet.live != nil,"hand association starts the real motion")
            app.autonomousInterruption?()
            check(app.pet.live==nil,"the learned action yields to speech")
            _=app.acceptMotion("@motion yaw 0 2 0.9 0")
            check(!learned.react(to:item,at:G(t+22)),"manual action cannot be replaced by a hand signal")
            app.pet.halt()
        }else{check(false,"two consecutive matching samples")}
        for i in 22...40 {_=feed(pose,i)}
        check(n==1,"holding the same hand does not repeatedly trigger")
        _=feed(nil,41,0);_=feed(nil,42,0);_=feed(pose,43);_=feed(pose,44)
        check(n==2,"lowering and raising the hand rearms recognition")
        tutor.begin("starlight",now:t+33)
        check(tutor.expire(t+90) && !tutor.teaching,"abandoned hand lesson times out")
        check(library.attach(nil,to:"星光礼") && Repertoire(file:url).find("星光礼")?.signal==nil,"removing a signal preserves the movement")
        tutor.reset()
    }
}
