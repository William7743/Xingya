import Cocoa
import CoreImage

/// Scope the camera tap to the category window. A read-only central preview
/// lets the user verify the same crop that the feature extractor would see.
final class ObjectViewfinder {
    let lesson:ObjectLesson
    private let lock=NSLock(),worker=DispatchQueue(label:"local.xingya.object-finder",qos:.utility)
    private var ci:CIContext?
    private var epoch:UInt64=0,active=false,inFlight=false,readyAt=0.0
    private var onPreview:((CGImage,Double)->Void)?
    init(file:URL?) { lesson=ObjectLesson(at:file) }
    func enable(_ callback:@escaping(CGImage,Double)->Void){
        lock.lock();epoch &+= 1;active=true;readyAt=0;onPreview=callback;lock.unlock()
    }
    func stop(){
        lock.lock();epoch &+= 1;active=false;onPreview=nil;lock.unlock()
        lesson.cancel()
        worker.async{[weak self] in self?.ci?.clearCaches();self?.ci=nil}
    }
    /// AVCapture queue. Never enqueue another preview behind pending work.
    func process(_ pixel:CVPixelBuffer,at time:Double,detailBusy:Bool)->Bool{
        lock.lock()
        let enabled=active,version=epoch,draw=active && !inFlight && time>=readyAt
        if draw {inFlight=true;readyAt=time+0.15}
        lock.unlock()
        if draw {
            worker.async { [weak self] in
                guard let self=self else{return}
                let result:CGImage?=autoreleasepool{
                    let w=CVPixelBufferGetWidth(pixel),h=CVPixelBufferGetHeight(pixel)
                    guard (96...4096).contains(w),(96...4096).contains(h) else{return nil}
                    let size=Int(Float(min(w,h))*0.80),rect=CGRect(x:(w-size)/2,y:(h-size)/2,width:size,height:size)
                    let scale=CGFloat(448)/CGFloat(size)
                    let view=CIImage(cvPixelBuffer:pixel).cropped(to:rect)
                        .transformed(by:CGAffineTransform(translationX:-rect.minX,y:-rect.minY))
                        .transformed(by:CGAffineTransform(a:-scale,b:0,c:0,d:scale,tx:448,ty:0))
                    if self.ci==nil {self.ci=CIContext(options:[.useSoftwareRenderer:true,.cacheIntermediates:false])}
                    return self.ci?.createCGImage(view,from:CGRect(x:0,y:0,width:448,height:448))
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self=self else{return}
                    self.lock.lock();self.inFlight=false
                    let show=self.active && self.epoch==version ? self.onPreview:nil
                    self.lock.unlock()
                    if let result,ProcessInfo.processInfo.systemUptime-time<0.65 {show?(result,time)}
                }
            }
        }
        if !enabled {return lesson.frameInFlight}
        if lesson.exclusiveBusy{
            if !detailBusy {lesson.step(pixel,at:time)}
            return true
        }
        return false
    }
}

final class ObjectStudy:NSObject,NSWindowDelegate {
    private unowned let app:Companion
    let finder:ObjectViewfinder
    private var memory:ObjectLesson {finder.lesson}
    private var panel:NSPanel?
    private var image=NSImageView(),icon=NSImageView()
    private var note=NSTextField(wrappingLabelWithString:""),state=NSTextField(labelWithString:"")
    private var classList=NSTextField(labelWithString:""),name=NSTextField()
    private var approve=NSButton(),teach=NSButton(),query=NSButton(),capture=NSButton(),cancel=NSButton(),save=NSButton(),clear=NSButton()
    private var openedHere=false,previewStamp = -10.0,askInEnglish=false
    private var previewOn=false
    var visible:Bool {panel?.isVisible == true}
    var busy:Bool {memory.exclusiveBusy}
    init(host:Companion,file:URL?){
        app=host;finder=ObjectViewfinder(file:file);super.init()
        memory.onEvent={ [weak self] event in self?.report(event) }
    }
    private func makePanel(){
        guard panel==nil else{return}
        let p=NSPanel(contentRect:R(x:0,y:0,width:578,height:410),styleMask:[.closable,.titled,.fullSizeContentView],backing:.buffered,defer:false)
        p.title="星芽 · 物品学习";p.titleVisibility = .hidden;p.titlebarAppearsTransparent=true;p.isReleasedWhenClosed=false;p.isMovableByWindowBackground=true
        p.delegate=self;p.level = .floating;p.hidesOnDeactivate=false;p.backgroundColor=rgb(0x141725);p.appearance=NSAppearance(named:.darkAqua)
        p.sharingType = .none
        panel=p
        let root=p.contentView!
        root.wantsLayer=true;root.layer?.backgroundColor=rgb(0x141725).cgColor
        note.stringValue="只有点击教学或猜一猜才会采集特征。画面仅供本机预览，关闭即丢弃。"
        let light=rgb(0xe9eefb),dim=rgb(0xadb5cc),aqua=rgb(0x8ae8db)
        func label(_ text:String,_ b:R,_ size:G,_ tint:NSColor,_ weight:NSFont.Weight = .regular,_ view:NSTextField?=nil){
            let v=view ?? NSTextField(labelWithString:text)
            v.stringValue=text;v.frame=b;v.textColor=tint;v.font = .systemFont(ofSize:size,weight:weight);root.addSubview(v)
        }
        func button(_ v:NSButton,_ text:String,_ b:R,_ handler:Selector,_ primary:Bool=false){
            v.frame=b;v.isBordered=false;v.wantsLayer=true;v.layer?.cornerRadius=8
            v.layer?.backgroundColor=(primary ? rgb(0x25524f):rgb(0x282e44)).cgColor
            v.attributedTitle=NSAttributedString(string:text,attributes:[.font:NSFont.systemFont(ofSize:12,weight:.medium),.foregroundColor:primary ? aqua:light])
            v.setAccessibilityLabel(text);v.target=self;v.action=handler;root.addSubview(v)
        }
        label("物品学习",R(x:22,y:343,width:136,height:32),23,light,.semibold)
        label("本机实验",R(x:132,y:348,width:80,height:19),12,aqua,.medium)
        label("视觉已关",R(x:333,y:347,width:223,height:20),12,dim,.medium,state);state.alignment = .right
        image.frame=R(x:22,y:106,width:224,height:224);image.imageScaling = .scaleProportionallyUpOrDown
        image.wantsLayer=true;image.layer?.backgroundColor=rgb(0x0b0e19).cgColor;image.layer?.borderColor=rgb(0x3d465f).cgColor;image.layer?.borderWidth=1;image.layer?.cornerRadius=15;image.layer?.masksToBounds=true
        root.addSubview(image)
        icon.image=NSImage(systemSymbolName:"viewfinder",accessibilityDescription:"中央预览区")
        icon.frame=R(x:106,y:191,width:56,height:56);icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor=rgb(0x7885a6);root.addSubview(icon)
        label("把物品放在左侧取景框中央",R(x:265,y:305,width:291,height:23),16,light,.semibold)
        label("缓慢转动物品，五个视角学一类。",R(x:265,y:281,width:291,height:20),13,dim)
        label("学会两类后，可用三个视角比较。",R(x:265,y:261,width:291,height:20),13,dim)
        name.frame=R(x:265,y:219,width:290,height:30);name.font = .systemFont(ofSize:14);name.placeholderString="类别名，如「蓝杯」或 blue cup"
        name.isBezeled=false;name.drawsBackground=false;name.textColor=light
        name.wantsLayer=true;name.layer?.backgroundColor=rgb(0x21263a).cgColor;name.layer?.cornerRadius=7
        name.layer?.borderWidth=1;name.layer?.borderColor=rgb(0x394364).cgColor
        name.placeholderAttributedString=NSAttributedString(string:" 类别名，如「蓝杯」或 blue cup",attributes:[.foregroundColor:dim])
        name.focusRingType = .none;name.maximumNumberOfLines=1
        name.cell?.usesSingleLineMode=true;name.cell?.isScrollable=true;root.addSubview(name)
        approve=NSButton(checkboxWithTitle:"框中只有物品，未拍到人脸或身体",target:self,action:#selector(confirm))
        approve.frame=R(x:264,y:185,width:295,height:23);approve.font = .systemFont(ofSize:12);root.addSubview(approve)
        button(teach,"教她识别",R(x:265,y:143,width:90,height:32),#selector(startTeaching),true)
        button(query,"猜一猜",R(x:365,y:143,width:90,height:32),#selector(startQuery))
        button(cancel,"停止",R(x:465,y:143,width:90,height:32),#selector(stop))
        label("",R(x:265,y:106,width:290,height:24),12,dim,.regular,classList);classList.lineBreakMode = .byTruncatingTail
        label(note.stringValue,R(x:22,y:55,width:534,height:42),13,aqua,.medium,note)
        note.maximumNumberOfLines=2;note.lineBreakMode = .byWordWrapping
        button(capture,"开启视觉",R(x:22,y:17,width:104,height:31),#selector(camera))
        button(save,"保存到本机",R(x:136,y:17,width:110,height:31),#selector(keep))
        button(clear,"清空类别",R(x:453,y:17,width:103,height:31),#selector(erase))
        label("仅保存类别名与数值特征",R(x:260,y:22,width:183,height:20),12,dim)
        p.initialFirstResponder=name;p.center()
    }
    var reviewView:NSView {makePanel();refresh();return panel!.contentView!}
    func show(){
        makePanel()
        if !visible {note.stringValue="只有点击教学或猜一猜才会采集特征。画面仅供本机预览，关闭即丢弃。";approve.state = .off}
        refresh();panel?.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        setVision(app.sight.active)
    }
    func close(){if visible {panel?.close()}else if previewOn || busy {endPreview()}}
    func windowWillClose(_ notification:Notification) {
        endPreview()
        name.stringValue=""
        if openedHere && app.sight.enabled {app.sight.stop()}
        openedHere=false
    }
    private func endPreview(){
        previewOn=false;previewStamp = -10;finder.stop()
        image.image=nil;icon.isHidden=false;approve.state = .off
        if panel != nil {refresh()}
    }
    func setVision(_ on:Bool){
        if !on {
            if !app.sight.enabled {openedHere=false}
            if previewOn || busy {endPreview()}else if panel != nil {refresh()}
            return
        }
        guard visible else{return}
        if !previewOn {
            previewOn=true
            finder.enable { [weak self] frame,time in
                guard let self,self.visible,self.app.sight.active else{return}
                self.previewStamp=time;self.icon.isHidden=true
                self.image.image=NSImage(cgImage:frame,size:NSSize(width:224,height:224))
                self.refresh()
            }
        }
        refresh()
    }
    private var free:Bool {!app.lesson.enabled && !app.signals.teaching && !app.pet.reach.engaged && !app.pet.busy}
    private var ready:Bool {
        visible && previewOn && app.sight.active && (0...0.75).contains(ProcessInfo.processInfo.systemUptime-previewStamp) && approve.state == .on && free
    }
    private func refresh(){
        let x=memory.snapshot,inProgress=x.exclusiveBusy,enough=x.completedCategories>=2
        let active=app.sight.active
        let running=x.mode != .idle
        state.stringValue=running ? "已采集 \(x.captured) / \(x.target)    ·    本机处理":(active ? "中央镜像预览   ·   不保存画面":app.sight.status.message)
        let values=memory.learnedLabels
        classList.stringValue=values.isEmpty ? "还没教过物品":"已学 \(values.count) 类"+(x.dirty ? " · 未保存    ":"    ")+values.joined(separator:"、")
        classList.toolTip=values.joined(separator:"、")
        let title=app.sight.enabled ? "关闭视觉":"开启视觉"
        capture.attributedTitle=NSAttributedString(string:title,attributes:[.foregroundColor:rgb(0xe9eefb),.font:NSFont.systemFont(ofSize:12,weight:.medium)]);capture.setAccessibilityLabel(title)
        approve.isEnabled=active && !inProgress
        let enabled=ready && !inProgress
        for (b,ok) in [(teach,enabled),(query,enabled && enough),(save,x.dirty && !x.storageLocked && !inProgress),(cancel,running),(clear,(!values.isEmpty || x.storageLocked) && !inProgress)]{
            b.isEnabled=ok;b.alphaValue=ok ? 1:0.40
        }
        name.isEnabled = !inProgress
        if x.storageLocked {note.stringValue="本机类别库无法安全读取。确认无需旧记录后，可选择清空类别。"}
    }
    @objc private func camera(){
        if !app.sight.enabled {openedHere=true}
        app.toggleVision()
        refresh()
    }
    @objc private func confirm(){refresh()}
    @objc private func startTeaching(){
        guard ready else{refresh();return}
        let title=name.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        if memory.learnedLabels.contains(where:{$0.caseInsensitiveCompare(title) == .orderedSame}){
            let ask=NSAlert();ask.messageText="重新学习「"+title+"」？";ask.informativeText="五个视角都合格后，之前的同名类别将被替换。";ask.addButton(withTitle:"重新学习");ask.addButton(withTitle:"取消")
            guard ask.runModal() == .alertFirstButtonReturn,ready else{return}
        }
        askInEnglish=app.lastLocaleEnglish
        if memory.beginTeach(label:title){approve.state = .off;app.visionSnapshot=nil;app.signals.reset()}
        refresh()
    }
    @objc private func startQuery(){
        guard ready else{refresh();return}
        askInEnglish=app.lastLocaleEnglish
        if memory.query(){approve.state = .off;app.visionSnapshot=nil;app.signals.reset()}
        refresh()
    }
    @objc private func stop(){memory.cancel();refresh()}
    @objc private func keep(){_=memory.save();refresh()}
    @objc private func erase(){
        let alert=NSAlert();alert.messageText="清空星芽学过的物品类别？"
        alert.informativeText="将删除内存和本机保存的类别名与数值特征。动作和说法记忆不会改变。"
        alert.addButton(withTitle:"取消");alert.addButton(withTitle:"清空类别")
        if alert.runModal() == .alertSecondButtonReturn {_=memory.clear();refresh()}
    }
    func abortForMovement(){
        if memory.exclusiveBusy {memory.cancel();note.stringValue="物品课程已取消。";approve.state = .off;refresh()}
    }
    private func report(_ e:ObjectLesson.Event){
        guard visible else{return}
        note.stringValue=e.chinese
        if e.kind == .learned {name.stringValue=""}
        refresh()
        if [.learned,.candidate,.unknown].contains(e.kind) && !app.pet.busy && !app.talkingNow {
            let words=e.text(english:askInEnglish)
            if app.chat.isVisible {app.write("本机视觉",words)}
            if !app.voice.hasPendingSpeech {app.say(words,monitorTurn:false)}
        }
    }
}

extension Companion {
    @objc func showObjectSchool(){objectStudy.show()}
}
