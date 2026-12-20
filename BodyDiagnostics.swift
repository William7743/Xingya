import Cocoa
import SceneKit

// An explicit offline diagnostic entrypoint. Never opens the microphone,
// initializes a camera session, sends a model request, or shows a user window.
// Exercise the same NSTextField submission, score, IK and neural feedback as UI.
enum BodyDiagnostics {
    static func verify(_ companion:Companion)->Int32 {
        var failures=0
        func check(_ name:String,_ condition:Bool){
            print(condition ? "PASS":"FAIL",name);fflush(stdout)
            if !condition {failures+=1}
        }
        companion.isStartup=true
        let pet=Pet(testing:true)
        companion.pet=pet
        companion.makeChat()
        pet.wandering=false;companion.voice.muted=true
        let view=SCNRenderer(device:nil,options:nil)
        view.scene=pet.body.scene;view.pointOfView=pet.body.camera
        view.prepare(pet.body.scene,shouldAbortBlock:nil)
        var count=0,totalFrames=0
        var cursor:G=0
        var samples=[Double]()
        func read(_ input:String){
            let t=ProcessInfo.processInfo.systemUptime
            guard Cue(input) != nil || companion.context.continuation(input) != nil else{check("parse "+input,false);return}
            companion.input.stringValue=input;companion.submit()
            cursor=pet.started;pet.lastTick=cursor-1/60
            check("chat command "+input,pet.live != nil && companion.input.stringValue.isEmpty && companion.brain.process==nil && !pet.busy)
            samples.append(1000*(ProcessInfo.processInfo.systemUptime-t))
        }
        var screenshots=0
        func draw(){
            SCNTransaction.flush()
            let shot=view.snapshot(atTime:Double(totalFrames)/60,with:NSSize(width:708,height:520),antialiasingMode:.multisampling2X)
            if shot.size.width>0 && shot.tiffRepresentation != nil {screenshots+=1}
        }
        func run(_ count:Int,_ body:(_ i:Int)->Void) {
            for i in 0..<count {autoreleasepool {
                cursor+=1/60;pet.tick(at:cursor);totalFrames+=1
                body(i)
            }}
        }
        var maxOut:Float=0,worst:Float=0,close=Float.greatestFiniteMagnitude
        read("拔剑挥砍")
        run(285){i in
            if pet.sword.grip>0.9 {
                count+=1
                if count==20 {
                    _=companion.respondToReach(.cursor(.right),english:false)
                    check("tracking cannot take away a sword in use",!pet.reach.engaged && pet.sword.engaged)
                }
            }
            maxOut=max(maxOut,pet.sword.bladeOut);worst=max(worst,pet.sword.contactError)
            if i==121 || i==141 {draw()}
        }
        check("draw grip slash sheathe",maxOut>0.999 && count>64 && worst<0.003 && pet.sword.strokes==1 && pet.sword.bladeOut==0)
        print("sword reach",maxOut,"maxGripErrorMM",worst*1000,"cuts",pet.sword.strokes)
        read("躺下")
        run(175){_ in }
        let head=pet.body["head"].simdWorldPosition,pelvis=pet.body["pelvis"].simdWorldPosition
        let up=pet.body.pose.simdWorldOrientation.act(V(0,0,1))
        let horizon=abs(head.y-pelvis.y),position=pet.panel.frame.origin
        draw()
        check("world supine",up.y>0.99 && horizon<0.034 && pet.rest.lying && abs(pet.rest.clearance)<0.008)
        run(100){_ in }
        check("retained on floor",pet.rest.lying && pet.live==nil && pet.goal==nil && position==pet.panel.frame.origin)
        print("lying frontY",up.y,"headPelvisHeightDifferenceMM",horizon*1000)
        _=companion.respondToReach(.cursor(.left),english:false)
        check("tracking cannot override a held floor pose",!pet.reach.engaged && pet.rest.lying)
        read("起来")
        run(160){_ in }
        check("upright after get up",!pet.rest.engaged && pet.body["head"].simdWorldPosition.y>1.45 && simd_length(pet.body.pose.simdPosition)<0.0001)
        read("抬起左手，然后用右手碰它，再分开")
        run(420){i in
            if !pet.handExit.active[0] && pet.hands.strengths[0]>0.99 {close=min(close,simd_distance(pet.hands.targets[0],pet.hands.reached[0]))}
            if i==120 {draw()}
        }
        check("contact with dynamic hand",close<0.02)
        read("挥左手");run(45){_ in }
        read("换另一只手");run(76){_ in }
        check("context mirrored wrist",pet.live?.tracks.contains{$0.key=="rwave"}==true)
        read("慢一点");run(10){_ in }
        check("slower context",pet.live?.tracks.contains{$0.key=="rwave"}==true)
        totalFrames+=ReachDiagnostics.verify(companion,at:cursor,check)
        totalFrames+=StarDiagnostics.verify(companion,check)
        SpeechCache.shared.warmGreetings()
        let loaded=Date().addingTimeInterval(3)
        while SpeechCache.shared.clip("Okay.")==nil && loaded.timeIntervalSinceNow>0 {
            RunLoop.main.run(until:Date().addingTimeInterval(0.008))
        }
        let voiceHits=["我在。","Hello.","I'm here."].filter{SpeechCache.shared.clip($0) != nil}
        check("local bilingual voice plus mouth timing",voiceHits.count==3)
        check("offscreen renders",screenshots==4)
        check("no sensors or model requested",!companion.sight.active && !companion.ear.active && companion.brain.process==nil)
        print("frames",totalFrames,"app submit milliseconds",samples,"failures",failures)
        return failures==0 ? 0:1
    }
}
