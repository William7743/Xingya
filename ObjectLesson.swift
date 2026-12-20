import Foundation
import CoreVideo
import CoreImage
import CoreGraphics

/// Explicit, finite visual category lessons. No device, desktop, or network
/// access. The caller must explain and review a central object-only frame before
/// beginning. Call step only from an already authorized camera worker. All
/// callbacks contain local data and must stay on the local UI path.
final class ObjectLesson {
    enum Kind:String {
        case teaching,querying,progress,retry,learned,candidate,unknown,cancelled,timeout,blocked,busy,invalidLabel,needCategories,unavailable,saved,cleared,storageError
    }
    struct Event {
        let kind:Kind,label:String?,captured:Int,target:Int
        let chinese:String,english:String
        func text(english useEnglish:Bool)->String {useEnglish ? english:chinese}
    }
    enum Mode:String {case idle,teach,query}
    struct Snapshot {
        let mode:Mode,captured:Int,target:Int,frameInFlight:Bool,activityBlocked:Bool
        let completedCategories:Int,dirty:Bool,storageConfigured:Bool,storageLocked:Bool
        var exclusiveBusy:Bool {mode != .idle || frameInFlight}
    }
    private struct Session {
        let mode:Mode,label:String?,epoch:UInt64,deadline:TimeInterval
        var nextCapture:TimeInterval
        var views=[ObjectCategoryCandidate.ReviewFrame]()
        var target:Int {mode == .teach ? 5:3}
        var interval:TimeInterval {mode == .teach ? 1.2:0.45}
        var minSeparation:Float {mode == .teach ? 0.08:0.025}
    }
    // Fixed, synthetic-benchmark calibration only. A result is worded as a
    // possible category. It does not confirm personal item identity.
    static let candidateThresholds=ObjectThresholds(distance:0.46266833,margin:0.24046245)
    private let lock=NSLock(),delivery:DispatchQueue
    private let worker=DispatchQueue(label:"local.xingya.objectLesson",qos:.utility)
    private let file:ObjectLessonFile?
    private var memory=ObjectMemory(),dirty=false,storageLocked=false
    private var epoch:UInt64=0,sequence:UInt64=0
    private var session:Session?,flight=false,blocked=false
    private var sink:((Event)->Void)?
    // Only the serialized feature worker touches these. No pixel buffers or
    // CGImages enter the session state or persistent memory.
    private var ci:CIContext?
    private final class BufferFlight {var buffer:CVPixelBuffer?;init(_ buffer:CVPixelBuffer){self.buffer=buffer}}
    private let extractor=ObjectFeatureExtractor()

    init(at url:URL?=nil,delivery:DispatchQueue = .main) {
        self.delivery=delivery;file=url.map{ObjectLessonFile(url:$0)}
        if let file=file {do {memory=try file.load()}catch{storageLocked=true}}
    }
    var onEvent:((Event)->Void)? {
        get {lock.lock();defer{lock.unlock()};return sink}
        set {lock.lock();sink=newValue;lock.unlock()}
    }
    var snapshot:Snapshot {
        lock.lock();defer{lock.unlock()}
        return Snapshot(mode:session?.mode ?? .idle,captured:session?.views.count ?? 0,target:session?.target ?? 0,
                        frameInFlight:flight,activityBlocked:blocked,completedCategories:memory.completedCount,
                        dirty:dirty,storageConfigured:file != nil,storageLocked:storageLocked)
    }
    var exclusiveBusy:Bool {snapshot.exclusiveBusy}
    var frameInFlight:Bool {snapshot.frameInFlight}
    var learnedLabels:[String] {lock.lock();defer{lock.unlock()};return memory.labels.map(\.name)}

    // Only call this after user explicitly agrees to keep the central crop object-only.
    @discardableResult func beginTeach(label:String)->Bool {
        lock.lock();defer{lock.unlock()}
        guard ObjectMemory.validName(label) else{
            emitLocked(.invalidLabel,"请输入简短的物品类别名称。","Use a short object category name.");return false
        }
        guard memory.canReplace(label) else{
            emitLocked(.unavailable,"类别库已满。","The category library is full.");return false
        }
        return startLocked(mode:.teach,label:label,timeout:15)
    }
    // Explicit inquiry only, no background recognition or automated actions.
    @discardableResult func query()->Bool {
        lock.lock();defer{lock.unlock()}
        if blocked || session != nil || flight{return startLocked(mode:.query,label:nil,timeout:8)}
        guard memory.completedCount>=2 else{
            emitLocked(.needCategories,"至少需要学会两类物品，才能比较类别。","Teach at least two categories before comparing them.");return false
        }
        return startLocked(mode:.query,label:nil,timeout:8)
    }
    private func startLocked(mode:Mode,label:String?,timeout:TimeInterval)->Bool {
        guard !blocked else{emitLocked(.blocked,"请先结束手部跟随或双臂示范。","Finish hand tracking or arm teaching first.");return false}
        guard session==nil,!flight else{emitLocked(.busy,"物品课程仍在进行或正在回收特征计算。","An object lesson or its feature processing is still active.");return false}
        epoch &+= 1;let ticket=epoch,now=ProcessInfo.processInfo.systemUptime
        session=Session(mode:mode,label:label,epoch:ticket,deadline:now+timeout,nextCapture:now)
        if mode == .teach {
            emitLocked(.teaching,"将物品放在中央，缓慢转动五个视角。","Center the object and turn it slowly through five views.",label:label,captured:0,target:5)
        }else{
            emitLocked(.querying,"将物品放在中央，缓慢转动，我会比较三个视角。","Center the object and turn it slowly; I will compare three views.",captured:0,target:3)
        }
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+timeout){[weak self] in self?.expire(ticket)}
        return true
    }
    private func expire(_ ticket:UInt64) {
        lock.lock();defer{lock.unlock()}
        guard let s=session,s.epoch==ticket else{return}
        // Timer and capture callbacks can race; generation invalidation makes
        // both completion routes discard stale work.
        timeoutLocked(s)
    }
    private func timeoutLocked(_ s:Session) {
        session=nil;epoch &+= 1
        emitLocked(.timeout,s.mode == .teach ? "没有收到五个足够不同的合格视角，本次教学未保存。":"没有收到三个合格视角，本次无法判断类别。",s.mode == .teach ? "Five distinct reviewed views were not collected; this lesson was discarded.":"Three reviewed views were not collected; the category is uncertain.",label:s.label,captured:s.views.count,target:s.target)
    }
    /// Set before starting fast fingertip or upper-body teaching. If a previous
    /// Apple request is in flight, wait for frameInFlight to become false before
    /// initiating the competing heavy request. The invalidated result is discarded.
    @discardableResult func setActivityBlocked(_ value:Bool)->Bool {
        lock.lock();defer{lock.unlock()}
        blocked=value
        if value,let s=session {
            session=nil;epoch &+= 1
            emitLocked(.blocked,"物品课程已停止，优先处理手部或双臂动作。","Object lesson stopped for hand or arm activity.",label:s.label,captured:s.views.count,target:s.target)
        }
        return !flight
    }
    func cancel() {
        lock.lock();defer{lock.unlock()}
        let s=session;session=nil;epoch &+= 1
        if s != nil || flight {emitLocked(.cancelled,"物品课程已取消。","Object lesson cancelled.",label:s?.label,captured:s?.views.count ?? 0,target:s?.target ?? 0)}
    }
    /// Explicit save only. Learning completion itself never modifies disk.
    @discardableResult func save()->Bool {
        lock.lock();defer{lock.unlock()}
        guard session==nil,!flight else{emitLocked(.busy,"请等待课程结束后保存。","Wait for the lesson to finish before saving.");return false}
        guard let file=file,!storageLocked else{
            emitLocked(.storageError,"本地物品库未配置或已锁定，无法保存。","The local library is unconfigured or locked; it was not saved.");return false
        }
        do {try file.save(memory);dirty=false;emitLocked(.saved,"物品类别已保存在本机。","Object categories saved locally.");return true}
        catch{emitLocked(.storageError,"本地物品库写入失败，内存内容仍可使用。","Local saving failed; the in-memory categories are still available.");return false}
    }
    /// Explicitly forget both committed and partial memory. If the designated
    /// file is unsafe or unavailable report a failure rather than claiming it was erased.
    @discardableResult func clear()->Bool {
        lock.lock();defer{lock.unlock()}
        session=nil;epoch &+= 1;memory.clear();dirty=false
        do {
            if let file=file {try file.clear()}
            storageLocked=false;emitLocked(.cleared,"物品类别学习记录已清空。","Object-category learning cleared.");return true
        }catch{
            storageLocked=true;emitLocked(.storageError,"内存记录已清空，无法安全清除本地文件。","Memory was cleared; the local file could not be safely erased.");return false
        }
    }

    /// Camera callback entry, accepts a borrowed buffer only while an explicit
    /// lesson is active. Retains at most one in-flight buffer; fast paths never
    /// block on a busy IO/state lock or Vision. Timestamp uses monotonic uptime.
    func step(_ pixel:CVPixelBuffer,at timestamp:TimeInterval,knownPersonInROI:Bool=false) {
        guard timestamp.isFinite,lock.try() else{return}
        defer{lock.unlock()}
        guard var s=session,!blocked,!flight else{return}
        let now=ProcessInfo.processInfo.systemUptime
        if now>=s.deadline {timeoutLocked(s);return}
        guard timestamp>=s.nextCapture,timestamp<=now+0.04,now-timestamp<0.75 else{return}
        s.nextCapture=timestamp+s.interval;session=s
        if knownPersonInROI {
            if s.mode == .query {
                session=nil;emitLocked(.unknown,"中央框中有人脸或身体，本次无法判断物品。","A face or body is in the center; the object category is uncertain.",captured:s.views.count,target:s.target)
            }else{
                emitLocked(.retry,"中央框中有人脸或身体，请移开后继续。","A face or body is in the center; move it out and try again.",label:s.label,captured:s.views.count,target:s.target)
            }
            return
        }
        flight=true;sequence &+= 1
        let ticket=s.epoch,id=sequence,box=BufferFlight(pixel)
        worker.async{[weak self] in
            guard let self=self else{return}
            let result:Result<ObjectFeatureExtractor.Result,Error>=autoreleasepool {
                defer {box.buffer=nil}
                guard self.isCurrent(ticket),let buffer=box.buffer else{return .failure(ObjectMemoryError.consent)}
                do {
                    let crop=try self.crop(buffer)
                    return .success(try self.extractor.captureReviewedCrop(crop,explicit:true,reviewedObjectOnly:true,knownPersonInROI:false))
                }catch{return .failure(error)}
            }
            self.ci?.clearCaches()
            self.finished(result,ticket:ticket,id:id)
        }
    }
    private func isCurrent(_ ticket:UInt64)->Bool {
        lock.lock();defer{lock.unlock()}
        return session?.epoch==ticket && !blocked && ProcessInfo.processInfo.systemUptime<(session?.deadline ?? 0)
    }
    private func crop(_ pixel:CVPixelBuffer)throws->CGImage {
        let w=CVPixelBufferGetWidth(pixel),h=CVPixelBufferGetHeight(pixel)
        guard (96...4096).contains(w),(96...4096).contains(h) else{throw ObjectMemoryError.image}
        let image=CIImage(cvPixelBuffer:pixel),size=Int(Float(min(w,h))*0.80)
        let rect=CGRect(x:(w-size)/2,y:(h-size)/2,width:size,height:size)
        let out=min(size,640),scale=CGFloat(out)/CGFloat(size)
        let centered=image.cropped(to:rect).transformed(by:CGAffineTransform(translationX:-rect.minX,y:-rect.minY)).transformed(by:CGAffineTransform(scaleX:scale,y:scale))
        if ci==nil {ci=CIContext(options:[.useSoftwareRenderer:true,.cacheIntermediates:false])}
        guard let cg=ci?.createCGImage(centered,from:CGRect(x:0,y:0,width:out,height:out)) else{throw ObjectMemoryError.image}
        return cg
    }
    private func finished(_ result:Result<ObjectFeatureExtractor.Result,Error>,ticket:UInt64,id:UInt64) {
        lock.lock();defer{lock.unlock()}
        flight=false
        guard var s=session,s.epoch==ticket,!blocked else{return}
        guard ProcessInfo.processInfo.systemUptime<s.deadline else{timeoutLocked(s);return}
        switch result {
        case .failure(let error):
            let privacy=(error as? ObjectMemoryError) == .privacy
            if s.mode == .query {
                session=nil;emitLocked(.unknown,privacy ? "中央框可能有人脸或身体，本次无法判断物品。":"这个视角没有通过本机视觉检查，暂时无法判断类别。",privacy ? "Possible face or body in the center; the category is uncertain.":"A view failed local vision checks; the category is uncertain.",captured:s.views.count,target:s.target)
            }else{
                emitLocked(.retry,privacy ? "中央框可能有人脸或身体，已拒绝这一视角。":"这个视角没有通过本机视觉检查，请再试。",privacy ? "Possible face or body in the center; this view was rejected.":"This view did not pass the local vision check; try another.",label:s.label,captured:s.views.count,target:s.target)
            }
        case .success(let captured):
            guard !s.views.contains(where:{$0.captured.feature.distance(to:captured.feature)<s.minSeparation}) else{
                if s.mode == .query {
                    session=nil;emitLocked(.unknown,"视角太接近，暂时无法判断类别。请稍微转动物品再试。","Views are too similar to be sure of the category. Turn the object a little and try again.",captured:s.views.count,target:s.target)
                }else{
                    emitLocked(.retry,"这个视角与前一个太接近，请稍微转动物品。","This view is too similar; turn the object a little.",label:s.label,captured:s.views.count,target:s.target)
                }
                return
            }
            s.views.append(.init(captureSequence:id,captured:captured));session=s
            if s.views.count<s.target {
                emitLocked(.progress,"已取得 \(s.views.count)/\(s.target) 个视角，请缓慢转动。","Collected \(s.views.count)/\(s.target) views; keep turning slowly.",label:s.label,captured:s.views.count,target:s.target);return
            }
            session=nil
            if s.mode == .teach,let label=s.label {
                do{try memory.replace(label:label,captures:s.views.map(\.captured));dirty=true
                    emitLocked(.learned,"已在内存中记录「\(label)」这一类别。","Learned the category “\(label)” in memory.",label:label,captured:s.target,target:s.target)
                }catch{emitLocked(.unavailable,"这组视角未能通过学习库校验。","These views could not be validated as a category.",label:label,captured:s.target,target:s.target)}
            }else if let match=ObjectCategoryCandidate.query(s.views,memory:memory,explicitQuery:true,thresholds:Self.candidateThresholds) {
                emitLocked(.candidate,match.tentativeText,"It looks like the category “\(match.category)” that you taught me. Please confirm.",label:match.category,captured:3,target:3)
            }else{
                emitLocked(.unknown,"暂时无法确定物品类别，请换个角度或告诉我类别。","I am unsure of the category; try another angle or tell me the category.",captured:3,target:3)
            }
        }
    }
    // Caller callbacks are never made under the state lock. Skip delayed
    // callbacks from a cancelled or superseded lesson generation.
    private func emitLocked(_ kind:Kind,_ zh:String,_ en:String,label:String?=nil,captured:Int=0,target:Int=0) {
        let event=Event(kind:kind,label:label,captured:captured,target:target,chinese:zh,english:en),ticket=epoch
        delivery.async{[weak self] in
            guard let self=self else{return}
            self.lock.lock();let callback=self.epoch==ticket ? self.sink:nil;self.lock.unlock()
            callback?(event)
        }
    }
}
