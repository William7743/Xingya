import Cocoa
import Metal
import IOSurface
import CoreVideo

/// IOSurface allocation and lifetime metadata. All pool operations run on the
/// single producer queue. CoreAnimation gets a surface only after GPU completion.
final class SurfaceFrame {
    let surface:IOSurfaceRef,texture:MTLTexture
    private(set) var pinned=false
    var retirementAcknowledged=false,retireAfter:TimeInterval?=nil
    init?(device:MTLDevice,width:Int,height:Int,colorSpace:CGColorSpace){
        let row=IOSurfaceAlignProperty(kIOSurfaceBytesPerRow,(width*4+255) & ~255)
        let properties:[CFString:Any]=[kIOSurfaceWidth:width,kIOSurfaceHeight:height,kIOSurfaceBytesPerElement:4,kIOSurfaceBytesPerRow:row,kIOSurfaceAllocSize:row*height,kIOSurfacePixelFormat:kCVPixelFormatType_32BGRA]
        guard let surface=IOSurfaceCreate(properties as CFDictionary),let profile=colorSpace.copyPropertyList() else{return nil}
        IOSurfaceSetValue(surface,kIOSurfaceColorSpace,profile)
        if let icc=colorSpace.copyICCData(){IOSurfaceSetValue(surface,kIOSurfaceICCProfile,icc)}
        let descriptor=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm_srgb,width:width,height:height,mipmapped:false)
        descriptor.storageMode = .shared;descriptor.usage = [.renderTarget]
        guard let texture=device.makeTexture(descriptor:descriptor,iosurface:surface,plane:0) else{return nil}
        self.surface=surface;self.texture=texture
    }
    func pin(){precondition(!pinned);IOSurfaceIncrementUseCount(surface);pinned=true}
    func unpin(){if pinned {IOSurfaceDecrementUseCount(surface);pinned=false}}
    deinit{unpin()}
}

final class SurfacePool {
    enum Borrow {case frame(SurfaceFrame),busy,failed}
    private let device:MTLDevice,colorSpace=CGColorSpace(name:CGColorSpace.sRGB)!
    private let capacity:Int,quarantine:TimeInterval
    private var slots=[SurfaceFrame]()
    private(set) var current:SurfaceFrame?
    private(set) var allocated=0,busy=0,externalBusy=0,usedPeak=0
    init(device:MTLDevice,capacity:Int=10,quarantine:TimeInterval=0.10){self.device=device;self.capacity=capacity;self.quarantine=quarantine}
    /// Retire a previous frame only after CA's transaction completion and a
    /// quarantine, then require IOSurface's *global* in-use state to be clear.
    /// Our own use-count pin covers queued GPU work and unpublished CA commits.
    private func releaseExpired(_ now:TimeInterval){
        for slot in slots where slot !== current && slot.retirementAcknowledged {
            if let at=slot.retireAfter,now>=at {slot.unpin();slot.retireAfter=nil;slot.retirementAcknowledged=false}
        }
    }
    func borrow(width:Int,height:Int,now:TimeInterval)->Borrow {
        releaseExpired(now)
        // Resize can discard only idle, externally released non-current surfaces.
        slots.removeAll{slot in slot !== current && !slot.pinned && !IOSurfaceIsInUse(slot.surface) && (slot.texture.width != width || slot.texture.height != height)}
        if let slot=slots.first(where:{$0 !== current && !$0.pinned && !IOSurfaceIsInUse($0.surface) && $0.texture.width==width && $0.texture.height==height}) {
            slot.pin();return .frame(slot)
        }
        if slots.contains(where:{!$0.pinned && IOSurfaceIsInUse($0.surface)}) {externalBusy+=1}
        guard slots.count<capacity else{busy+=1;return .busy}
        guard let slot=SurfaceFrame(device:device,width:width,height:height,colorSpace:colorSpace) else{return .failed}
        slots.append(slot);allocated+=1;usedPeak=max(usedPeak,slots.count);slot.pin();return .frame(slot)
    }
    func published(_ frame:SurfaceFrame,now:TimeInterval){
        if let old=current,old !== frame {old.retireAfter=now+quarantine}
        current=frame
    }
    func acknowledgeRetirement(_ frame:SurfaceFrame){frame.retirementAcknowledged=true}
    func discardUnpublished(_ frame:SurfaceFrame){if frame !== current {frame.unpin()}}
    var slotCount:Int {slots.count}
}
