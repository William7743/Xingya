import Cocoa
import SceneKit
import Metal
import QuartzCore
import IOSurface

/// One scene render or command buffer in flight, one replaceable newest request.
/// Metal resolves into an IOSurface for Core Animation. The backup
/// renderer uses a leased CGDataProvider if shared surfaces are unavailable.
/// No display drawable is ever awaited while holding the scene graph lock.
/// This lock protects small metadata only and is never held across rendering,
/// drawable acquisition, graphics-driver calls, or dispatch to another thread.
final class LatestFrame<Request> {
    private let lock=NSLock()
    private var pending:Request?,running=false,stopped=false
    func submit(_ request:Request)->Bool {
        lock.lock();defer{lock.unlock()}
        guard !stopped else{return false}
        pending=request
        guard !running else{return false}
        running=true;return true
    }
    func takeOrStop()->Request? {
        lock.lock();defer{lock.unlock()}
        guard !stopped,let request=pending else{running=false;return nil}
        pending=nil;return request
    }
    func stop(){lock.lock();stopped=true;pending=nil;lock.unlock()}
}

/// Worker-owned SceneKit renderer. A supplied, already acquired Metal target
/// prevents SceneKit from calling CAMetalLayer.nextDrawable inside its render lock.
final class SceneFrameEncoder {
    let device:MTLDevice,queue:MTLCommandQueue,renderer:SCNRenderer
    static let pixelFormat:MTLPixelFormat = .bgra8Unorm_srgb
    private var colorMSAA:MTLTexture?,depthMSAA:MTLTexture?
    private weak var scene:SCNScene?
    private weak var camera:SCNNode?
    init?(device:MTLDevice){
        guard device.supportsTextureSampleCount(2),let queue=device.makeCommandQueue() else{return nil}
        self.device=device;self.queue=queue
        renderer=SCNRenderer(device:device,options:nil)
        guard renderer.renderingAPI == .metal else{return nil}
    }
    private func attachment(_ format:MTLPixelFormat,_ width:Int,_ height:Int)->MTLTexture? {
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:width,height:height,mipmapped:false)
        d.textureType = .type2DMultisample;d.sampleCount=2;d.storageMode = .private;d.usage = .renderTarget
        return device.makeTexture(descriptor:d)
    }
    func encode(scene:SCNScene,camera:SCNNode?,time:TimeInterval,into target:MTLTexture)->MTLCommandBuffer? {
        let w=target.width,h=target.height
        guard w>0,h>0,target.pixelFormat==Self.pixelFormat,target.sampleCount==1 else{return nil}
        if colorMSAA?.width != w || colorMSAA?.height != h {
            guard let color=attachment(Self.pixelFormat,w,h),let depth=attachment(.depth32Float,w,h) else{return nil}
            colorMSAA=color;depthMSAA=depth
        }
        guard let command=queue.makeCommandBuffer() else{return nil}
        if self.scene !== scene {renderer.scene=scene;self.scene=scene;self.camera=nil}
        if self.camera !== camera {renderer.pointOfView=camera;self.camera=camera}
        let pass=MTLRenderPassDescriptor(),color=pass.colorAttachments[0]!
        color.texture=colorMSAA;color.resolveTexture=target;color.loadAction = .clear
        color.clearColor=MTLClearColorMake(0,0,0,0);color.storeAction = .multisampleResolve
        pass.depthAttachment.texture=depthMSAA;pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth=1;pass.depthAttachment.storeAction = .dontCare
        renderer.render(atTime:time,viewport:CGRect(x:0,y:0,width:w,height:h),commandBuffer:command,passDescriptor:pass)
        return command
    }
}

private struct SceneFrameRequest {
    let scene:SCNScene,camera:SCNNode?,time:TimeInterval,pixels:CGSize
}
private protocol FrameOutput:AnyObject {
    var layer:CALayer {get}
    var failure:(()->Void)? {get set}
    func submit(_ request:SceneFrameRequest)
    func stop()
}

private final class MetalFramePump:FrameOutput {
    private var idleSince:TimeInterval?
    let layer=CALayer()
    private let encoder:SceneFrameEncoder,pool:SurfacePool
    private let latest=LatestFrame<SceneFrameRequest>()
    private let worker=DispatchQueue(label:"xingya.frames.iosurface",qos:.userInteractive)
    var failure:(()->Void)?
    init?(device:MTLDevice){
        guard let encoder=SceneFrameEncoder(device:device) else{return nil}
        self.encoder=encoder;pool=SurfacePool(device:device)
        layer.isOpaque=false;layer.contentsGravity = .resize
    }
    func submit(_ request:SceneFrameRequest){if latest.submit(request){worker.async{self.drawNext()}}}
    func stop(){latest.stop()}
    private func retry(){worker.async{self.drawNext()}}
    private func fail(){latest.stop();DispatchQueue.main.async{[weak self] in self?.failure?()}}
    private func drawNext(){
        autoreleasepool {
            guard let request=latest.takeOrStop() else{return}
            let drawStart=ProcessInfo.processInfo.systemUptime,w=Int(request.pixels.width),h=Int(request.pixels.height)
            let frame:SurfaceFrame
            switch pool.borrow(width:w,height:h,now:drawStart){
            case .frame(let candidate):frame=candidate;idleSince=nil
            case .busy:
                // Never block the main thread or allocate unbounded surfaces.
                // An unusually long stall switches to the CGImage provider.
                if let first=idleSince,drawStart-first>1.5 {fail();return}
                if idleSince==nil {idleSince=drawStart}
                retry();return
            case .failed:fail();return
            }
            let previous=pool.current
            guard let command=encoder.encode(scene:request.scene,camera:request.camera,time:request.time,into:frame.texture) else{pool.discardUnpublished(frame);fail();return}
            command.addCompletedHandler{[weak self] buffer in
                guard let self=self else{return}
                guard buffer.status == .completed else{self.worker.async{self.pool.discardUnpublished(frame);self.fail()};return}
                DispatchQueue.main.async {
                    CATransaction.begin();CATransaction.setDisableActions(true)
                    if let previous=previous {
                        CATransaction.setCompletionBlock{[weak self] in self?.worker.async{[weak self] in self?.pool.acknowledgeRetirement(previous)}}
                    }
                    self.layer.contents=frame.surface
                    CATransaction.commit()
                    self.worker.async {
                        self.pool.published(frame,now:ProcessInfo.processInfo.systemUptime)
                        self.drawNext()
                    }
                }
            }
            command.commit()
        }
    }
}

/// CGImage and Core Animation may keep an old frame after the next frame is
/// published. The provider owns a lease. Only its release callback may recycle
/// the buffer, on whichever thread drops the last image reference.
private final class FrameBuffers {
    private let lock=NSLock()
    private var spare=[MTLBuffer]()
    private var size=0
    private let device:MTLDevice
    init(_ device:MTLDevice){self.device=device}
    func borrow(_ bytes:Int)->MTLBuffer? {
        lock.lock()
        if size != bytes {size=bytes;spare=[]}
        let existing=spare.popLast()
        lock.unlock()
        return existing ?? device.makeBuffer(length:bytes,options:.storageModeShared)
    }
    func recycle(_ buffer:MTLBuffer){
        lock.lock();defer{lock.unlock()}
        if buffer.length==size && spare.count<3 {spare.append(buffer)}
    }
    private final class Lease {
        let pool:FrameBuffers,buffer:MTLBuffer
        init(_ pool:FrameBuffers,_ buffer:MTLBuffer){self.pool=pool;self.buffer=buffer}
        deinit {pool.recycle(buffer)}
    }
    func provider(_ buffer:MTLBuffer)->CGDataProvider? {
        let retained=Unmanaged.passRetained(Lease(self,buffer))
        let provider=CGDataProvider(dataInfo:retained.toOpaque(),data:buffer.contents(),size:buffer.length) { raw,_,_ in
            guard let raw=raw else{return}
            Unmanaged<Lease>.fromOpaque(raw).release()
        }
        if provider==nil {retained.release()}
        return provider
    }
}

private final class ImageFramePump:FrameOutput {
    let layer=CALayer()
    private let encoder:SceneFrameEncoder
    private let latest=LatestFrame<SceneFrameRequest>()
    private let worker=DispatchQueue(label:"xingya.frames.metal",qos:.userInteractive)
    private var target:MTLTexture?
    private let pool:FrameBuffers
    private let colorSpace=CGColorSpace(name:CGColorSpace.sRGB)!
    private let alpha=CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue))
    var failure:(()->Void)?
    init?(device:MTLDevice){
        guard let encoder=SceneFrameEncoder(device:device) else{return nil}
        self.encoder=encoder;self.pool=FrameBuffers(device)
        layer.isOpaque=false
        layer.contentsGravity = .resize
    }
    func submit(_ request:SceneFrameRequest){
        if latest.submit(request){worker.async{self.drawNext()}}
    }
    func stop(){latest.stop()}
    private func retry(){worker.async{self.drawNext()}}
    private func fail(){latest.stop();DispatchQueue.main.async{[weak self] in self?.failure?()}}
    private func drawNext(){
        autoreleasepool {
            guard let request=latest.takeOrStop() else{return}
            let w=Int(request.pixels.width),h=Int(request.pixels.height),row=(Int(request.pixels.width)*4+255) & ~255
            if target?.width != w || target?.height != h {
                let descriptor=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:SceneFrameEncoder.pixelFormat,width:w,height:h,mipmapped:false)
                descriptor.storageMode = .private;descriptor.usage = .renderTarget
                target=encoder.device.makeTexture(descriptor:descriptor)
            }
            guard let target=target,let storage=pool.borrow(row*h) else{fail();return}
            guard let command=encoder.encode(scene:request.scene,camera:request.camera,time:request.time,into:target),
                  let blit=command.makeBlitCommandEncoder() else{fail();return}
            blit.copy(from:target,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),sourceSize:MTLSize(width:w,height:h,depth:1),to:storage,destinationOffset:0,destinationBytesPerRow:row,destinationBytesPerImage:row*h)
            blit.endEncoding()
            command.addCompletedHandler{[weak self] buffer in
                guard let self=self else{return}
                guard buffer.status == .completed else {self.fail();return}
                self.worker.async {
                    autoreleasepool {
                        guard let provider=self.pool.provider(storage),
                              let image=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:row,space:self.colorSpace,bitmapInfo:self.alpha,provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent) else{self.fail();return}
                        DispatchQueue.main.async {
                            CATransaction.begin();CATransaction.setDisableActions(true)
                            self.layer.contents=image
                            CATransaction.commit()
                            self.retry()
                        }
                    }
                }
            }
            command.commit()
        }
    }
}

private final class FramePumpFallbackView:SCNView {
    override var isOpaque:Bool {false}
    override func hitTest(_ point:NSPoint)->NSView? {nil}
}

/// Drop-in Pet stage. NSView/CA geometry is main-thread owned. The render worker
/// owns the scene encoder, texture and transfer buffers.
final class FramePumpSurface:NSView {
    private var pump:FrameOutput?,fallback:SCNView?
    private var nextFrame:TimeInterval=0,lastPixels=CGSize.zero,lastFPS=0
    private weak var camera:SCNNode?
    var scene:SCNScene? {
        didSet {
            camera=scene?.rootNode.childNodes(passingTest:{node,_ in node.camera != nil}).first
            fallback?.scene=scene;fallback?.pointOfView=camera;nextFrame=0;requestFrame()
        }
    }
    var backgroundColor:NSColor = .clear {didSet {fallback?.backgroundColor=backgroundColor}}
    var antialiasingMode:SCNAntialiasingMode = .multisampling2X {didSet {if antialiasingMode != .multisampling2X {switchToFallback()};fallback?.antialiasingMode=antialiasingMode}}
    var rendersContinuously=false {didSet {fallback?.rendersContinuously=rendersContinuously}}
    var preferredFramesPerSecond=30 {didSet {fallback?.preferredFramesPerSecond=preferredFramesPerSecond}}
    override var isOpaque:Bool {false}
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    override init(frame:NSRect){
        super.init(frame:frame);wantsLayer=true
        if let device=MTLCreateSystemDefaultDevice(),let pump=MetalFramePump(device:device) {
            self.pump=pump
            pump.failure={[weak self] in self?.switchToImage()}
            layer?.addSublayer(pump.layer)
            refreshLayerGeometry()
        }else{switchToFallback()}
    }
    required init?(coder:NSCoder){fatalError()}
    deinit{pump?.stop()}
    private func switchToImage(){
        guard fallback==nil else{return}
        guard let device=MTLCreateSystemDefaultDevice(),let replacement=ImageFramePump(device:device) else{switchToFallback();return}
        pump?.stop();pump?.layer.removeFromSuperlayer()
        pump=replacement
        replacement.failure={[weak self] in self?.switchToFallback()}
        layer?.addSublayer(replacement.layer)
        nextFrame=0;refreshLayerGeometry();requestFrame()
    }
    private func switchToFallback(){
        guard fallback==nil else{return}
        pump?.stop();pump?.layer.removeFromSuperlayer();pump=nil
        let view=FramePumpFallbackView(frame:bounds)
        view.autoresizingMask=[.height,.width];view.scene=scene;view.pointOfView=camera
        view.backgroundColor=backgroundColor;view.antialiasingMode=antialiasingMode
        view.rendersContinuously=rendersContinuously;view.preferredFramesPerSecond=preferredFramesPerSecond
        addSubview(view);fallback=view;view.needsDisplay=true
    }
    private func refreshLayerGeometry(){
        guard let layer=pump?.layer else{return}
        let scale=window?.backingScaleFactor ?? 1
        CATransaction.begin();CATransaction.setDisableActions(true)
        if layer.frame != bounds {layer.frame=bounds}
        if layer.contentsScale != scale {layer.contentsScale=scale}
        CATransaction.commit()
    }
    override func layout(){super.layout();refreshLayerGeometry();requestFrame()}
    override func viewDidMoveToWindow(){super.viewDidMoveToWindow();nextFrame=0;refreshLayerGeometry();requestFrame()}
    override func viewDidChangeBackingProperties(){super.viewDidChangeBackingProperties();nextFrame=0;refreshLayerGeometry();requestFrame()}
    func requestFrame(){
        if let fallback=fallback {fallback.needsDisplay=true;return}
        guard let pump=pump,let scene=scene,window?.isVisible==true,!isHiddenOrHasHiddenAncestor else{return}
        let size=convertToBacking(bounds).size
        let pixels=CGSize(width:size.width.rounded(),height:size.height.rounded())
        guard pixels.width>0,pixels.height>0 else{return}
        let t=ProcessInfo.processInfo.systemUptime,fps=max(1,preferredFramesPerSecond),period=1.0/Double(fps)
        if pixels != lastPixels || fps != lastFPS {nextFrame=t;lastPixels=pixels;lastFPS=fps}
        guard t+0.001>=nextFrame else{return}
        nextFrame=max(t-period,nextFrame)+period
        pump.submit(SceneFrameRequest(scene:scene,camera:camera,time:t,pixels:pixels))
    }
}
