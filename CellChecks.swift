import AppKit

enum CellChecks {
    static func verify(_ app:Companion,_ ok:(Bool,String)->Void,_ snap:(NSView,String)->Void){
        precondition(app.pet.testing)
        let history=app.brain.history.count
        for formula in [false,true] {
            let args=Astra.arguments(full:true,sol:true,formula:formula)
            ok(args.contains("gpt-6.2-sol") && args.contains("model_reasoning_effort=\"high\"") &&
               args.contains("--no-subagents") && args.contains("read-only") && args.contains("shell_tool") &&
               !args.contains("danger-full-access") && !args.contains(where:{$0.contains("service_tier") || $0.contains("ultrafast")}),
               "Sol helpers request high effort at default speed and no tools")
        }
        let chat=Astra.arguments(full:false,sol:false,formula:false)
        ok(chat.contains(modelID) && chat.contains("read-only") && !chat.contains("gpt-6.2-sol"),"main Astra chat isolated from helper settings")
        ok(CellQuestion.parse("给我看一颗神经元") == .show && CellQuestion.parse("How do your neurons work?") == .how &&
           CellQuestion.parse("别打开神经元内部")==nil && CellQuestion.parse("! 看细胞")==nil &&
           CellQuestion.parse("打开神经元内部？")==nil,"explicit bilingual cell questions and negations")
        ok(app.acceptWords("你的神经元有树突吗？",fromEar:false,fast:"") && app.transcript.string.contains(app.pet.cortex.compartments ? "轴突起始段":"单点模式"),"explain actual cell mode locally")
        ok(app.acceptWords("How do your neurons work?",fromEar:false,fast:"") &&
           app.transcript.string.contains(app.pet.cortex.compartments ? "axon initial segment":"Point mode"),"explain synthetic neurons in English")
        ok(app.acceptWords("打开神经元内部",fromEar:true,fast:"收起神经元窗口",nativeFinal:true) &&
           app.transcript.string.contains("两次识别没核对上"),"conflicting ASR cannot open the inspector")
        ok(app.acceptWords("刚才放电几次",fromEar:false,fast:"") && app.transcript.string.contains("没有可以核对"),"no fabricated spikes while detached")
        ok(CellQuestion.decoded("你有树秃吗",paired:"你有树突吗") == .how &&
           CellQuestion.decoded("你有树秃吗",paired:"别开") == nil &&
           CellQuestion.parse("Open the neuron inspector.") == .show,"spoken fallback requires a matching complete question")
        var detector=VisualImpulse()
        var areas=[CortexRegion](repeating:CortexRegion(),count:95)
        areas[21].roles=1;areas[21].side=1;areas[68].roles=1;areas[68].side=2
        areas[21].activity=11;areas[68].activity=7
        ok(detector.observe(areas,16,0).weight==0,"large bilateral visual response needs lateral contrast")
        ok(detector.observe([],16,0).weight==0,"missing areas invalidate visual history")
        areas[68].activity=0
        let impulse=detector.observe(areas,16,-0.6)
        ok(impulse.weight==1 && impulse.target(-0.6)>0.90,"fresh visual spikes reverse gaze after reset")
        areas[68].activity=Float.nan
        ok(detector.observe(areas,16,0).weight==0,"no impulsive gaze on invalid spike rates")
        let room=CellRoom(),worker=RegionalWorker()
        ok(worker.setup(48640,compartments:true),"separate detailed network")
        room.status(enabled:true,detailed:true,ready:true,failed:false,resting:false,total:48640,cost:0)
        var x=CortexInput(),last=RegionalWorker.Packet()
        for i in 0..<32 {
            x.locomotion=i>=6 && i<28 ? 1:0;x.command=x.locomotion
            last=worker.solve(x,16,display:true,observe:room.region)
            room.append(last.samples,area:last.observing ?? -1)
            room.status(enabled:true,detailed:true,ready:true,failed:false,resting:false,total:48640,cost:last.ms)
        }
        let t=room.live,spikes=t.filter{$0.fired != 0}
        ok(t.count==400 && t.first?.tick==113 && t.last?.tick==512 && t.allSatisfy{$0.cell==t.first?.cell},"native 2ms trace holds one source across batches")
        ok(!spikes.isEmpty && t.contains{$0.coincidence>0} && t.contains{$0.nearArrivals>0} && t.contains{$0.farArrivals>0},"coincidence, threshold, local and distant deliveries")
        room.inspectSpike()
        ok(room.held != nil && room.current?.fired==1,"freeze on the last real threshold crossing")
        snap(room,"cell-spike")
        let before=room.current?.tick
        for _ in 0..<8 {room.append(worker.solve(CortexInput(),16,display:true,observe:9).samples,area:9)}
        ok(room.current?.tick==before && room.live.last?.tick==640,"freeze never stops active simulation")
        room.seek(room.index+1)
        ok(room.current?.nearArrivals==77 && room.current?.farArrivals==0,"one step later real local axon packets are visible")
        snap(room,"cell-arrivals")
        room.freeze();ok(room.current?.tick==640,"return to live signal")
        room.select(21);room.append(last.samples,area:9)
        ok(room.samples.isEmpty,"no sample leakage between labels")
        x=CortexInput();x.visualL=1
        for _ in 0..<24 {last=worker.solve(x,16,display:true,observe:21)}
        let aim=NeuralDrive(last)
        ok(aim.gaze < -0.45 && last.samples.count==16 && last.samples[0].cell != t.first?.cell,"left input drives gaze and the observed region changed")
        worker.reset()
        let first=worker.solve(CortexInput(),16,display:false,observe:21)
        ok(first.samples.first?.tick==1 && first.samples.first?.nearArrivals==0 && first.intent.movement==0,"trace, memory and queues reset with network")
        ok(worker.solve(x,16,display:false).samples.isEmpty,"hidden inspector has no trace")
        ok(worker.setup(24320,compartments:false),"same worker can return to point mode")
        last=worker.solve(x,16,display:true,observe:21)
        ok(last.report.cells==24320 && last.samples.isEmpty,"single point never invents a dendrite")
        ok(app.brain.history.count==history && !app.sight.enabled && !app.ear.active && app.brain.process==nil,"cell checks independent of chat, sensors and model")
        print("CELL samples",t.count,"spikes",spikes.count,"id",Int(t[0].cell)+1,"left gaze",aim.gaze)
    }
}
