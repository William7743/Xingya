import Cocoa

/// A one-shot demonstration is acquired only inside the drawing area or
/// during a deliberately armed interval of an already open Vision session.
final class StrokeStudio:NSObject,NSWindowDelegate {
    private unowned let host:Companion
    let book:StrokeBook
    private var panel:NSPanel?
    private let canvas=StrokeCanvas(frame:R(x:22,y:132,width:320,height:320))
    private var slots=[StrokeKey]()
    private var learn=StrokeKey("示范新笔迹",R(x:22,y:466,width:150,height:32))
    private var guess=StrokeKey("猜后半笔",R(x:180,y:466,width:162,height:32))
    private var live=StrokeKey("镜头示范",R(x:362,y:466,width:111,height:32))
    private var combine=StrokeKey("混合创作",R(x:445,y:425,width:85,height:29))
    private var reset=StrokeKey("清空画板",R(x:482,y:466,width:111,height:32))
    private var left=StrokeKey("用左手画",R(x:22,y:43,width:150,height:38))
    private var right=StrokeKey("用右手画",R(x:180,y:43,width:162,height:38))
    private var save=StrokeKey("保存这一笔",R(x:362,y:43,width:130,height:38))
    private var erase=StrokeKey("删除",R(x:501,y:43,width:92,height:38))
    private let subtitle=NSTextField(labelWithString:""),tip=NSTextField(wrappingLabelWithString:"")
    private let countLabel=NSTextField(labelWithString:""),privacy=NSTextField(labelWithString:"")
    private var recall=false,confirmUntil:G=0
    private var lesson:TipLesson?
    private var timer:Timer?
    var recording:Bool {lesson != nil}
    var visible:Bool {panel?.isVisible==true}
    private var viewLoaded:Bool {panel != nil}
    private var message="画一笔给我看。学会后，我可以换一只手再画。"
    init(host:Companion,file:URL?){self.host=host;book=StrokeBook(file:file);super.init()}
    private func create(){
        if viewLoaded{return}
        let p=NSPanel(contentRect:R(x:0,y:0,width:615,height:562),styleMask:[.titled,.closable,.fullSizeContentView],backing:.buffered,defer:false)
        panel=p;p.title="星芽 · 教她画一笔";p.delegate=self
        p.titleVisibility = .hidden;p.titlebarAppearsTransparent=true;p.level = .floating
        p.isReleasedWhenClosed=false;p.isMovableByWindowBackground=true;p.hidesOnDeactivate=false;p.sharingType = .none
        p.backgroundColor=rgb(0x111525);p.appearance=NSAppearance(named:.darkAqua)
        let root=p.contentView!
        root.wantsLayer=true;root.layer?.backgroundColor=rgb(0x111525).cgColor
        let white=rgb(0xedf0fa),gray=rgb(0xa1aac8),aqua=rgb(0x85e8e6)
        @discardableResult func label(_ text:String,_ x:G,_ y:G,_ width:G,_ height:G,_ font:G,_ color:C,_ weight:NSFont.Weight = .regular,_ field:NSTextField?=nil)->NSTextField {
            let f=field ?? NSTextField(labelWithString:"");f.stringValue=text
            f.frame=R(x:x,y:y,width:width,height:height);f.textColor=color;f.font = .systemFont(ofSize:font,weight:weight)
            f.isSelectable=false;f.isEditable=false;f.isBezeled=false;f.drawsBackground=false;f.lineBreakMode = .byTruncatingTail
            root.addSubview(f);return f
        }
        func key(_ button:StrokeKey,_ s:Selector,_ t:StrokeKey.Tint = .quiet) {
            button.tint=t;button.target=self;button.action=s;root.addSubview(button)
        }
        label("教她画一笔",22,507,183,32,21,white,.semibold)
        label("",195,510,398,21,12.5,gray,.medium,subtitle).alignment = .right
        key(learn,#selector(teachMode));key(guess,#selector(guessMode))
        key(reset,#selector(clearPad));key(live,#selector(toggleLive))
        live.toolTip="需要先在聊天中开启视觉。倒计时后，在镜头前用一只手的食指画一笔。"
        guess.toolTip="先保存一个或多个图案，再在左边画出其中一个的开头。"
        root.addSubview(canvas)
        canvas.setAccessibilityLabel("在此处按住鼠标或触控板，画出一笔连续的线条")
        label("我的笔迹",362,426,81,25,16,white,.semibold)
        key(combine,#selector(blend))
        combine.toolTip="保存两种不同的笔迹后，用它们的运动参数创作新图案。"
        label("",533,429,60,19,12,gray,.medium,countLabel).alignment = .right
        for i in 0..<StrokeBook.capacity {
            let x=362+120*(i%2),y=330-96*(i/2)
            let b=StrokeKey("第 \(i+1) 笔",R(x:x,y:y,width:111,height:87));b.tag=i;b.tile=true
            slots.append(b);key(b,#selector(selectTile(_:)))
        }
        label("",22,88,571,36,13,aqua,.medium,tip)
        tip.lineBreakMode = .byWordWrapping;tip.maximumNumberOfLines=2
        key(left,#selector(playLeft));key(right,#selector(playRight),.primary)
        key(save,#selector(store));key(erase,#selector(remove),.danger)
        label("亮蓝是示范，粉色是我学到的路径。仅点击保存才将可复现图形的参数留在本机。",22,11,571,21,11.5,gray,.regular,privacy)
        canvas.began={ [weak self] in
            guard let self else{return}
            self.confirmUntil=0;self.book.reset()
            self.message=self.recall ? "画到一半停下，我会先猜，等你确认再动手。":"我在看。松开鼠标后，我会试着学这条线。"
            self.refresh(updateBoard:false)
        }
        canvas.submitted={ [weak self] pts in self?.accept(pts) }
        canvas.cancelled={ [weak self] in
            self?.message="这笔超出了画板或太长。请在方格里重新画一笔。";self?.refresh()
        }
        p.initialFirstResponder=learn;p.center()
        if book.locked {message="原有笔迹存档不可读，我会保留它。这次可以练习，无法保存。"}
        refresh()
    }
    func show(guess:Bool=false){
        create()
        if !visible,let screen=host.pet.panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame,let p=panel {
            let r=host.pet.panel.frame
            let preferRight=r.midX<screen.midX
            let x=preferRight ? r.maxX+14:r.minX-p.frame.width-14
            p.setFrameOrigin(fit(P(x:x,y:screen.midY-p.frame.height/2),p.frame.size,screen))
        }
        if guess {guessMode()}
        if !host.pet.testing {panel?.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)}
        refresh()
    }
    var reviewView:NSView {create();refresh();return panel!.contentView!}
    func close(){if visible {panel?.close()}else{discard()}}
    func windowWillClose(_ notification:Notification){discard()}
    private func discard(){cancelCamera();book.reset();recall=false;confirmUntil=0;canvas.display([]);message="画一笔给我看。学会后，我可以换一只手再画。"}
    func cancelCamera(_ why:String="这次镜头示范已停止。"){
        guard recording else{return}
        finishCamera();book.reset();message=why;refresh()
    }
    private func finishCamera(){
        lesson=nil;timer?.invalidate();timer=nil
        host.sight.followFingertip = host.pet.reach.source == .fingertip
        canvas.phase="";canvas.accepting=true
    }
    private func refresh(updateBoard:Bool=true) {
        guard viewLoaded else{return}
        let on = !recording
        learn.tint=recall ? .quiet:.active;guess.tint=recall ? .active:.quiet
        learn.isEnabled=on;guess.isEnabled=on && book.count>0
        canvas.guessing=recall;canvas.accepting=on
        combine.isEnabled=on && book.count>=2;combine.needsDisplay=true
        countLabel.stringValue="\(book.count) / \(StrokeBook.capacity)"
        subtitle.stringValue=recording ? "镜头示范 · 只读指尖位置":book.summary
        tip.stringValue=message
        for (i,tile) in slots.enumerated(){
            let shape=book.miniatures[i]
            tile.isEnabled=on && !shape.isEmpty;tile.stroke=shape
            tile.tint=book.selected==i ? .active:.quiet
            tile.title=shape.isEmpty ? "空位 \(i+1)":"第 \(i+1) 笔"
            tile.setAccessibilityLabel(tile.title);tile.needsDisplay=true
        }
        live.title=on ? "镜头示范":"结束采集";live.tint=on ? .quiet:.danger
        reset.isEnabled=on
        erase.title=confirmUntil>now() ? "确认删除":"删除";erase.isEnabled=on && book.selected != nil
        save.isEnabled=on && book.canSave
        let has=on && book.plan != nil
        left.isEnabled=has;right.isEnabled=has
        for b in [live,learn,guess,reset,erase,save,left,right]{b.setAccessibilityLabel(b.title);b.needsDisplay=true}
        if updateBoard {canvas.display(book.input,book.learned,prefix:book.suggestion?.fraction)}
        panel?.invalidateCursorRects(for:canvas)
    }
    @objc func clearPad(){
        guard !recording else{return}
        confirmUntil=0;book.reset()
        message=recall ? "画一段已保存笔迹的开头。我会在粉色虚线里画出猜测。":"画一笔给我看。学会后，我可以换一只手再画。";refresh()
    }
    @objc private func teachMode(){guard !recording else{return};recall=false;clearPad()}
    @objc func guessMode(){guard !recording else{return};recall=book.count>0;clearPad()
        if !recall {message="请先教我一笔，点「保存这一笔」后再来猜。";refresh()}
    }
    @objc private func selectTile(_ b:StrokeKey){
        guard !recording,book.select(b.tag) else{return}
        confirmUntil=0;message="第 \(b.tag+1) 笔。选左手或右手，我会用指尖把它画出来。";refresh()
    }
    func accept(_ points:[SIMD2<Float>]){
        guard !recording else{return}
        confirmUntil=0
        if book.observe(points,guess:recall) {
            if let pick=book.suggestion {
                message="我猜是第 \(pick.index+1) 笔。粉色虚线是后半段。选一只手，让我从头把它画完。"
            }else{
                message=book.count==StrokeBook.capacity ? "学会了。可以直接画，保存前请先删除一个旧图案。":"学会了。现在可以选一只手让我画，也可以先保存，之后只画开头让我猜。"
            }
        }else{
            message=recall ? "我拿不准。换一个更有特点的开头，或者多画一点。":"这笔还没学稳。请试一条稍长、清晰且连续的曲线。"
        }
        refresh()
    }
    @objc private func blend(){_=invent(en:false)}
    @discardableResult func invent(en:Bool)->String {
        let cortex=host.pet.cortex
        if recording {return en ? "Finish the demonstration first.":"请先做完这次示范。"}
        if book.count<2 {
            message=en ? "Save two different strokes first.":"请先保存两种不同的笔迹，再让我把它们合在一起。"
        }else if !cortex.available || cortex.last.rates.count != 95 {
            message=en ? "I need the regional simulation running for this.":"请先开启仿人脑模拟，等一组活动数据。"
        }else if book.compose(rates:cortex.last.rates,gaze:cortex.drive.gaze),let idea=book.composition{
            confirmUntil=0;recall=false
            let percent=Int((100*idea.fraction).rounded())
            message=en ? "I mixed strokes \(idea.first+1) and \(idea.second+1). Choose a hand to see me draw the result.":"我把\(idea.pair)按 \(100-percent)% 和 \(percent)% 混合，想出了这条新曲线。选一只手让我画吧。"
        }else{
            message=en ? "I need two more distinct paths to make a new one.":"我还没找到合适的新曲线，换两条差别更大的线试试。"
        }
        refresh();return message
    }
    @objc private func store(){
        guard !recording else{return}
        do{
            let i=try book.save()
            message="已保存第 \(i+1) 笔。选「猜后半笔」后，试着只画它的开头。"
        }catch{message="这次没有保存成功，原来的笔迹保持不变。"}
        refresh()
    }
    @objc private func remove(){
        guard !recording,let i=book.selected else{return}
        guard confirmUntil>=now() else{
            confirmUntil=now()+5;message="要从本机删除第 \(i+1) 笔吗？请在 5 秒内再点一次。";refresh()
            let at=confirmUntil
            DispatchQueue.main.asyncAfter(deadline:.now()+5.05){[weak self] in
                guard let self,self.confirmUntil==at else{return}
                self.confirmUntil=0;self.message="已取消删除。";self.refresh()
            }
            return
        }
        confirmUntil=0
        do{
            try book.erase(i)
            if book.count==0 {recall=false}
            message="已删除第 \(i+1) 笔。"
        }catch{message="删除失败，已保留原笔迹。"}
        refresh()
    }
    @objc private func playRight(){_=play(.right,slot:nil,en:false)}
    @objc private func playLeft(){_=play(.left,slot:nil,en:false)}
    func play(_ hand:LiveReachHand,slot:Int?,en:Bool)->String {
        func feedback(_ line:String)->String{message=line;refresh();return line}
        guard !recording else{return feedback(en ? "Let me finish watching first.":"我还在看示范。")}
        confirmUntil=0
        if let i=slot,!book.select(i) {return feedback(en ? "That slot is empty.":"这个位置还没有保存笔迹。")}
        guard let pen=book.plan,let motion=book.preview else{
            return feedback(en ? "Draw one continuous line in my drawing window first.":"先到「教她画一笔」里给我示范，或选一个已保存的图案。")
        }
        guard host.beginTrace(pen,side:hand,title:"你的笔迹") else{
            return feedback(en ? "Let me stand up in full body view with my hands free first.":"需要全身站好并空出双手，等我手上动作结束再试。")
        }
        let model=motion.unitCount
        host.starExplanation = en ? "I fitted \(model) smooth basis functions to one example. I used those weights to generate a path and corrected my fingertip as I drew.":"我用 \(model) 个高斯基函数学你画的曲线，把学到的权重放回运动方程，再一边画一边修正食指的位置。"
        if let idea=book.composition {
            host.starExplanation=en ? "I used my simulated activity to mix the movement weights of strokes \(idea.first+1) and \(idea.second+1). I tested the new path before moving.":"我根据模拟脑区的活动，混合了\(idea.pair)的运动参数。检查新路线后，我才动手画。"
        }
        let side=hand == .left ? (en ? "left":"左手"):(en ? "right":"右手")
        if book.composition != nil {return feedback(en ? "I'll draw the new shape with my \(side) hand.":"我用\(side)画这个新图案。")}
        return feedback(en ? "I'll draw what you taught me with my \(side) hand.":"我用\(side)画你教我的这一笔。")
    }
    @objc private func toggleLive(){
        if recording {cancelCamera();return}
        guard host.sight.active else{
            message="先在聊天窗点击「开启视觉」，再回来点「镜头示范」。也可以直接在左边画。";refresh();return
        }
        guard !host.pet.busy,!host.pet.reach.engaged,!host.signals.teaching,!host.lesson.enabled,
              !host.objectStudy.visible,!host.pet.examining,!host.pet.drag else {
            message="请结束跟随、骨骼查看或其他示范后再试。";refresh();return
        }
        confirmUntil=0;book.reset();host.signals.reset();lesson=TipLesson(time:Double(now()))
        host.sight.followFingertip=true
        message="请只伸出一只手。倒计时后，用食指连续画约四秒。"
        timer=Timer.scheduledTimer(withTimeInterval:0.06,repeats:true){[weak self] _ in self?.tickCamera()}
        refresh();tickCamera()
    }
    func visual(_ sample:VisionSample){
        guard recording,sample.handUpdated else{return}
        let point=sample.indexTip.map{SIMD2<Float>(Float(1-$0.x),Float($0.y))}
        lesson?.input(point,hands:sample.handAvailable ? sample.handCount:0,sample:sample.timestamp,at:Double(now()))
        tickCamera()
    }
    private func tickCamera(){
        guard visible,host.sight.active,!host.lesson.enabled,!host.signals.teaching,!host.objectStudy.visible,
              !host.pet.busy,!host.pet.reach.engaged,!host.pet.examining else{cancelCamera();return}
        lesson?.tick(Double(now()))
        guard let value=lesson else{return}
        switch value.state {
        case .ready(let seconds):canvas.phase="准备好食指 · \(seconds)"
        case .capturing(let seconds):
            canvas.phase="正在学 · 剩余 \(seconds) 秒";canvas.display(value.points)
        case .failed(let line):cancelCamera(line)
        case .complete:finishCamera();accept(value.points)
        }
    }
}
