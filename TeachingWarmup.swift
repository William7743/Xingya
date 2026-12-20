import Foundation
import CoreGraphics
import Vision

/// One opt-in synthetic body-model preparation. This object has no capture
/// session, device, permissions logic or raw camera input. Detailed face/body
/// requests and optional scene requests take leases on the same small gate;
/// preparation waits for all leases to drain and blocks new ones until done.
final class TeachingWarmup {
    enum State: Equatable {
        case off, idle, waiting, preparing, ready, cancelling
        case failed(String)

        var message: String {
            switch self {
            case .off: return "人体模型预热已关闭"
            case .idle: return "人体模型可提前准备 · 无需摄像头"
            case .waiting: return "等待当前视觉检测结束 · 不接收新详细帧"
            case .preparing: return "正在使用合成图准备人体模型 · 无需摄像头"
            case .ready: return "人体模型已准备，可开始示范"
            case .cancelling: return "正在结束本次人体模型预热"
            case .failed(let reason): return "人体模型预热未完成 · " + reason
            }
        }
    }

    typealias RegisterCancellation = (@escaping () -> Void) -> Bool
    typealias Work = (RegisterCancellation) throws -> Bool
    private let lock = NSLock()
    // Vision's nested Metal/CoreML initialization can starve at background
    // QoS. Utility keeps explicit preparation responsive without UI priority;
    // the shared lease still prevents competing detailed Vision requests.
    private let queue = DispatchQueue(label:"local.xingya.teaching-prewarm",qos:.utility)
    private let work: Work
    private let thermalAllowed: () -> Bool
    private let onState: (State) -> Void
    private var enabled = false
    private var ready = false
    private var pending = false
    private var running = false
    private var manual = false
    private var cancellationRequested = false
    private var cancelWork: (() -> Void)?
    private var job = UUID()
    private var failure: String?
    private var detailInUse = false
    private var sceneInUse = false
    private var deliveredState: State? // main queue only

    init(work: @escaping Work = TeachingWarmup.synthetic,
         thermalAllowed: @escaping () -> Bool = TeachingWarmup.coolEnough,
         onState: @escaping (State) -> Void = { _ in }) {
        self.work=work; self.thermalAllowed=thermalAllowed; self.onState=onState
    }

    var state: State {
        lock.lock();defer{lock.unlock()}
        if running { return cancellationRequested ? .cancelling : .preparing }
        if pending { return .waiting }
        if !enabled { return .off }
        if ready { return .ready }
        if let error=failure { return .failed(error) }
        return .idle
    }

    func setEnabled(_ value:Bool) {
        lock.lock()
        guard value != enabled else {lock.unlock();return}
        enabled=value
        let cancel: (() -> Void)?
        if !value {
            pending=false; failure=nil
            if running { cancellationRequested=true; cancel=cancelWork } else { cancel=nil }
        } else {failure=nil;cancel=nil}
        lock.unlock()
        cancel?(); notify()
    }

    /// No periodic retries. One manual request or explicitly started teaching
    /// can prepare the model; duplicate requests share the same pending job.
    @discardableResult func request(manual manualRequest:Bool, refreshReady:Bool=false) -> Bool {
        lock.lock()
        guard enabled,!cancellationRequested else {lock.unlock();return false}
        if ready && !refreshReady {lock.unlock();return true}
        manual=manual || manualRequest
        if running || pending {lock.unlock();return true}
        // A new explicit lesson may probe the already-prepared process cache
        // again with a synthetic frame. If the OS evicted it, the next cold
        // load still takes place before any real teaching frame is retained.
        if refreshReady {ready=false}
        guard thermalAllowed() else {
            failure="设备温度较高，请稍后手动重试";manual=false
            lock.unlock();notify();return false
        }
        failure=nil;pending=true
        let next=beginIfQuietLocked()
        lock.unlock()
        notify();if let token=next{launch(token)}
        return true
    }

    /// Leaving a lesson cancels preparation that was started for that lesson.
    /// An independently requested prewarm remains a deliberate user action.
    func cancelLesson(){cancelPending(onlyAutomatic:true)}
    func cancelPreparation(){cancelPending(onlyAutomatic:false)}

    private func cancelPending(onlyAutomatic:Bool) {
        lock.lock()
        guard (!onlyAutomatic || !manual), pending || running else {lock.unlock();return}
        pending=false
        let cancel: (() -> Void)?
        if running {cancellationRequested=true;cancel=cancelWork}else{manual=false;cancel=nil}
        lock.unlock()
        cancel?();notify()
    }

    /// Reserve before a camera buffer is retained by a detailed queue. If
    /// teaching is enabled but not yet warm, no real body frame is admitted.
    func acquireDetail(teaching:Bool)->Bool{
        lock.lock();defer{lock.unlock()}
        guard !pending,!running,!detailInUse else {return false}
        if teaching && enabled && !ready {return false}
        detailInUse=true;return true
    }

    func releaseDetail(){
        lock.lock();detailInUse=false;let wasPending=pending
        let next=beginIfQuietLocked();lock.unlock()
        if wasPending{notify()}
        if let token=next{launch(token)}
    }

    /// Ordinary scene classification may normally coexist with face detail;
    /// neither may overlap a synthetic cold-model preparation.
    func acquireScene()->Bool{
        lock.lock();defer{lock.unlock()}
        guard !pending,!running,!sceneInUse else{return false}
        sceneInUse=true;return true
    }

    func releaseScene(){
        lock.lock();sceneInUse=false;let wasPending=pending
        let next=beginIfQuietLocked();lock.unlock()
        if wasPending{notify()}
        if let token=next{launch(token)}
    }

    private func beginIfQuietLocked()->UUID?{
        guard enabled,pending,!running,!detailInUse,!sceneInUse else{return nil}
        guard thermalAllowed() else {pending=false;manual=false;failure="设备温度较高，请稍后手动重试";return nil}
        pending=false;running=true;cancellationRequested=false;job=UUID()
        return job
    }

    private func launch(_ token:UUID){
        queue.async { [self] in
            let succeeded:Bool
            do {succeeded=try autoreleasepool { try work { cancel in self.register(cancel,token:token) } }}
            catch {succeeded=false}
            finish(token,success:succeeded)
        }
    }

    private func register(_ cancel:@escaping()->Void,token:UUID)->Bool{
        lock.lock()
        let current=running && job==token && enabled && !cancellationRequested
        if current {cancelWork=cancel}
        lock.unlock()
        if !current{cancel()}
        return current
    }

    private func finish(_ token:UUID,success:Bool){
        lock.lock()
        guard running,job==token else{lock.unlock();return}
        let cancelled=cancellationRequested
        running=false;manual=false;cancellationRequested=false;cancelWork=nil
        if success && !cancelled {ready=true;failure=nil}
        else if !cancelled && enabled {failure="本机 Vision 未能准备模型，请手动重试"}
        lock.unlock();notify()
    }

    private func notify(){
        DispatchQueue.main.async { [weak self] in
            guard let self=self else{return}
            let current=self.state
            guard self.deliveredState != current else{return}
            self.deliveredState=current;self.onState(current)
        }
    }

    private static func coolEnough()->Bool {
        let state=ProcessInfo.processInfo.thermalState
        return state == .nominal || state == .fair
    }

    private static func synthetic(register:RegisterCancellation)throws->Bool{
        // Same body-pose request configuration as ImitationVisionAdapter.
        let request=VNDetectHumanBodyPoseRequest()
        request.preferBackgroundProcessing=true
        guard register({request.cancel()}) else{return false}
        let size=256
        guard let context=CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:size*4,
          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{return false}
        context.setFillColor(red:0.4,green:0.4,blue:0.4,alpha:1)
        context.fill(CGRect(x:0,y:0,width:size,height:size))
        guard let image=context.makeImage() else{return false}
        try VNImageRequestHandler(cgImage:image,orientation:.up,options:[:]).perform([request])
        return true
    }
}
