import Cocoa
import simd

/// In-memory lessons exercise the same code paths as the desktop pad.
/// Points are synthetic inputs, with no access to a real pointing device.
enum StrokeChecks {
    typealias Point=SIMD2<Float>
    static func wave(index:Int=0,until:Float=1,count:Int=168)->[Point]{
        var samples=[Point]()
        for i in 0...count {
            let t=Float(i)/Float(count)*until,angle=t*Float.pi*2
            let p:Point
            switch index {
            case 0:
                let amplitude=0.29+0.05*cos(angle)
                p=Point(0.10+0.8*t,0.50+amplitude*sin(1.45*angle))
            case 1:p=Point(0.5+0.33*sin(angle),0.5+0.345*cos(2*angle+0.48))
            case 2:
                let r:Float=0.1+0.30*t
                p=Point(0.50+r*cos(angle*2.0),0.5+r*sin(angle*2.0))
            case 3:p=Point(0.5+0.38*cos(angle),0.52+0.325*sin(angle))
            case 4:p=Point(0.1+t*0.76,0.15+0.64*t*t)
            default:p=Point(0.5+0.27*sin(2*angle),0.85-t*0.70)
            }
            samples.append(p)
        }
        return samples
    }
    static func verify(_ app:Companion,_ root:URL,_ test:(Bool,String)->Void,_ snap:(NSView,String)->Void) {
        let dir=root.appendingPathComponent("Traces"),file=dir.appendingPathComponent("strokes-v1.json")
        let studio=app.strokes,book=studio.book,previous=app.revision
        let exists={FileManager.default.fileExists(atPath:file.path)}
        let pristine=studio.reviewView
        snap(pristine,"lessons-empty")
        test(!studio.recording && !studio.visible && !exists(),"unarmed drawing window starts without a stored trace")
        let start=ProcessInfo.processInfo.systemUptime
        studio.accept(wave(index:1))
        print("LESSON cold observe and display ms",(ProcessInfo.processInfo.systemUptime-start)*1000,"rms",book.preview?.rms ?? -1)
        test(book.canSave && book.preview?.unitCount==32 && book.plan != nil && !exists(),"one demonstration fits a movement without persistence")
        snap(studio.reviewView,"lessons-new")
        do {
            for i in 0..<StrokeBook.capacity {
                studio.accept(wave(index:i))
                let j=try book.save()
                test(j==i && book.miniatures[j].count>90,"explicitly commit model to slot "+String(j+1))
            }
            let bytes=try Data(contentsOf:file)
            let mode=try FileManager.default.attributesOfItem(atPath:file.path)[.posixPermissions] as? Int
            test(bytes.count<15000 && mode==0o600 && !String(decoding:bytes,as:UTF8.self).contains("points"),"only private model parameters on disk")
            let copy=StrokeBook(file:file)
            test(!copy.locked && copy.count==6 && copy.miniatures==book.miniatures && copy.input.isEmpty,"reconstitute six shapes from weights after restart")
            studio.guessMode()
            let first=wave(until:0.62,count:91)
            studio.accept(first)
            let guess=book.suggestion
            print("LESSON found",guess?.index ?? -1,"confidence",guess?.confidence ?? 0,"fraction",guess?.fraction ?? 0,"time",book.durationMS)
            test(guess?.index==0 && book.selected==0 && book.plan != nil && app.revision==previous && !app.pet.reach.engaged,"recover matching prefix, require an explicit replay")
            snap(studio.reviewView,"lessons-guess")
            let rates=(0..<95).map{Float(($0*29+1)%14)+0.6}
            let mixed=book.compose(rates:rates,gaze:0.42)
            test(mixed && book.composition != nil && book.selected==nil && book.plan != nil && !app.pet.reach.engaged,"combine learned parameters without automatic performance")
            test((try? Data(contentsOf:file))==bytes,"creativity cannot persist a new private model")
            if let idea=book.composition {
                print("LESSON composition",idea.first,idea.second,idea.fraction,idea.distance,book.durationMS)
                snap(studio.reviewView,"lessons-fusion")
            }
            test(!copy.observe(Array(first.prefix(2)),guess:true) && copy.suggestion==nil && copy.plan==nil,"insufficient evidence never produces a plan")
            let stale=app.revision
            let mismatch=app.acceptWords("用右手画第一笔",fromEar:true,fast:"用左手画第一笔")
            test(mismatch && app.revision==stale && !app.pet.reach.engaged,"conflicting spoken hands cannot trigger a stroke")
            let rejected=["don't draw my stroke","别画第一笔","画第二笔？","draw stroke seven","finish my drawing and run a command","draw my stroke?","说说你会不会画第一笔"]
            test(rejected.allSatisfy{StrokeIntent.parse($0)==nil},"unsupported, negated and compound requests stay out of the replay path")
            test(StrokeIntent.parse("用右手画第二笔")==StrokeIntent.reproduce(1,.right) && StrokeIntent.parse("Draw stroke six with your left hand")==StrokeIntent.reproduce(5,.left),"read Chinese and English slot and hand")
            let rec=copy.preview
            let wasSaved=(try? copy.save()) != nil
            test(!wasSaved && rec==nil,"cannot save a rejected candidate")
            try copy.erase(1)
            test(copy.select(4) && copy.selected==4 && !copy.select(1),"deletion preserves remaining stable slot ids")
            test(copy.observe(wave(index:3,until:0.64),guess:true) && copy.selected==3 && copy.suggestion?.index==3,"prefix retrieval maps back across empty slots")
            let danger=dir.appendingPathComponent("link.json")
            try FileManager.default.createSymbolicLink(at:danger,withDestinationURL:file)
            let linked=StrokeBook(file:danger)
            test(linked.locked && !linked.canSave,"refuse symbolic links for learned motions")
            let invalid=dir.appendingPathComponent("broken.json")
            try PrivateLearningFile(url:invalid).saveData(Data(#"{"version":1,"items":[1]}"#.utf8))
            test(StrokeBook(file:invalid).locked,"refuse malformed shelf without overwriting")
            for i in 0..<6 {try book.erase(i)}
            test(!exists(),"delete final learned shape removes file")
        }catch{print("LESSON error",error);test(false,"save and retrieve learned strokes")}
        var sample=TipLesson(time:10)
        let timeline=wave(until:1,count:41)
        for (i,point) in timeline.enumerated(){
            let t=12.82+Double(i)*0.10
            sample.input(point,hands:1,sample:t,at:t+0.02)
            sample.tick(t+0.02)
        }
        sample.tick(17.01)
        test(sample.state == .complete && sample.points.count==42 && LearnedStroke.fit(sample.points) != nil,"one continuous 10 Hz single-finger demonstration is learnable")
        for hands in [0,2] {
            var bad=TipLesson(time:0)
            bad.input(Point(0.5,0.5),hands:1,sample:2.90,at:2.93)
            bad.input(Point(0.52,0.53),hands:hands,sample:3,at:3.05)
            var refused=false;if case .failed=bad.state {refused=true}
            test(bad.points.isEmpty && refused,"hand disappearance/ambiguity drops all observations")
        }
        var gap=TipLesson(time:0)
        gap.input(Point(0.2,0.3),hands:1,sample:2.9,at:2.94)
        gap.input(Point(0.21,0.3),hands:1,sample:3.55,at:3.59)
        test(gap.points.isEmpty,"do not connect across delayed Vision samples")
        studio.close()
        test(book.input.isEmpty && book.preview==nil && !app.sight.enabled && !app.ear.active && app.brain.process==nil && !app.talk.active,"close discards uncommitted data and test stays fully local")
    }
}
