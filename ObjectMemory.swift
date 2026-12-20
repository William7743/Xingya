import Foundation
import CoreGraphics
import Vision
import ImageIO
import Darwin

/// Offline experimental object descriptors. Pin the verified Vision feature
/// print revision. A different revision or shape requires fresh demonstrations.
struct ObjectFeature: Codable, Equatable {
    static let revision=2
    static let count=768
    private(set) var bytes:Data
    init(_ values:[Float]) throws {
        guard values.count==Self.count else{throw ObjectMemoryError.feature}
        var words=values.map{$0.bitPattern.littleEndian}
        bytes=words.withUnsafeMutableBytes{Data($0)}
        guard isValid else{throw ObjectMemoryError.feature}
    }
    var values:[Float] {
        guard bytes.count==4*Self.count else{return []}
        return bytes.withUnsafeBytes{raw in
            (0..<Self.count).map{Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:$0*4,as:UInt32.self)))}
        }
    }
    var isValid:Bool {
        let v=values
        guard v.count==Self.count,v.allSatisfy(\.isFinite) else{return false}
        let norm=v.reduce(0){$0+$1*$1}
        return norm.isFinite && (0.96...1.04).contains(norm)
    }
    func distance(to other:ObjectFeature)->Float {
        let a=values,b=other.values
        guard a.count==Self.count,b.count==Self.count else{return .infinity}
        return sqrt(zip(a,b).reduce(Float(0)){$0+($1.0-$1.1)*($1.0-$1.1)})
    }
}

enum ObjectMemoryError:Error {case privacy,consent,image,feature,capacity,label,duplicate,corrupt,storage}

/// The caller explicitly reviews that the central object-only crop contains no
/// person or portrait. Local face/body detectors are additional vetoes. They
/// cannot guarantee detection of every partial face or depiction of a person.
final class ObjectFeatureExtractor {
    struct Result {
        let feature:ObjectFeature, milliseconds:Double, privacyMilliseconds:Double
        fileprivate init(feature:ObjectFeature,milliseconds:Double,privacyMilliseconds:Double){self.feature=feature;self.milliseconds=milliseconds;self.privacyMilliseconds=privacyMilliseconds}
    }
    func capture(_ image:CGImage,explicit:Bool,reviewedObjectOnly:Bool,knownPersonInROI:Bool)throws->Result {
        guard explicit,reviewedObjectOnly else{throw ObjectMemoryError.consent}
        guard !knownPersonInROI else{throw ObjectMemoryError.privacy}
        guard (96...4096).contains(image.width),(96...4096).contains(image.height) else{throw ObjectMemoryError.image}
        let size=Int(Float(min(image.width,image.height))*0.80)
        let rect=CGRect(x:(image.width-size)/2,y:(image.height-size)/2,width:size,height:size)
        guard let crop=image.cropping(to:rect) else{throw ObjectMemoryError.image}
        return try captureReviewedCrop(crop,explicit:explicit,reviewedObjectOnly:reviewedObjectOnly,knownPersonInROI:knownPersonInROI)
    }
    func captureReviewedCrop(_ crop:CGImage,explicit:Bool,reviewedObjectOnly:Bool,knownPersonInROI:Bool)throws->Result {
        guard explicit,reviewedObjectOnly else{throw ObjectMemoryError.consent}
        guard !knownPersonInROI else{throw ObjectMemoryError.privacy}
        guard (76...1024).contains(crop.width),(76...1024).contains(crop.height) else{throw ObjectMemoryError.image}
        let start=ProcessInfo.processInfo.systemUptime
        let face=VNDetectFaceRectanglesRequest();face.usesCPUOnly=true;face.preferBackgroundProcessing=true
        let upper=VNDetectHumanRectanglesRequest();upper.usesCPUOnly=true;upper.upperBodyOnly=true;upper.preferBackgroundProcessing=true
        let body=VNDetectHumanRectanglesRequest();body.usesCPUOnly=true;body.upperBodyOnly=false;body.preferBackgroundProcessing=true
        let handler=VNImageRequestHandler(cgImage:crop,orientation:.up,options:[:])
        try handler.perform([face,upper,body])
        guard let faces=face.results,let uppers=upper.results,let bodies=body.results,
              faces.isEmpty,uppers.isEmpty,bodies.isEmpty else{throw ObjectMemoryError.privacy}
        let privateDone=ProcessInfo.processInfo.systemUptime
        let request=VNGenerateImageFeaturePrintRequest();request.usesCPUOnly=true;request.preferBackgroundProcessing=true
        guard VNGenerateImageFeaturePrintRequest.supportedRevisions.contains(ObjectFeature.revision) else{throw ObjectMemoryError.feature}
        request.revision=ObjectFeature.revision
        request.imageCropAndScaleOption = .scaleFill
        try handler.perform([request])
        guard let observation=request.results?.first,observation.elementType == .float,
              observation.elementCount==ObjectFeature.count,observation.data.count==ObjectFeature.count*4 else{throw ObjectMemoryError.feature}
        let feature=try ObjectFeature(observation.data.withUnsafeBytes{Array($0.bindMemory(to:Float.self))})
        return Result(feature:feature,milliseconds:1000*(ProcessInfo.processInfo.systemUptime-start),privacyMilliseconds:1000*(privateDone-start))
    }
}

struct ObjectThresholds: Codable {let distance:Float,margin:Float}
/// Names and prototypes remain separate. Images, feature-observation archives,
/// person records and transcripts are not accepted by this data format.
struct ObjectMemory:Codable {
    struct Label:Codable,Equatable {let id:UUID,name:String}
    struct Prototype:Codable,Equatable {let id:UUID,feature:ObjectFeature}
    struct Match {let id:UUID,name:String,distance:Float,runnerUp:Float?,margin:Float?}
    static let limit=16,examplesPerObject=5,minimumExamples=5,maxFileBytes=500_000
    private(set) var schema=1,revision=ObjectFeature.revision,dimension=ObjectFeature.count
    private(set) var labels:[Label]=[],prototypes:[Prototype]=[]

    static func validName(_ name:String)->Bool {
        let n=name.precomposedStringWithCanonicalMapping
        guard n==name,name==name.trimmingCharacters(in:.whitespacesAndNewlines),
              (1...12).contains(name.unicodeScalars.count),!name.contains("  "),
              let first=name.unicodeScalars.first,let last=name.unicodeScalars.last,
              first.value != 32,first.value != 45,last.value != 32,last.value != 45 else{return false}
        let allowed=name.unicodeScalars.allSatisfy{u in
            (0x41...0x5a).contains(u.value)||(0x61...0x7a).contains(u.value) ||
            (0x30...0x39).contains(u.value)||(0x3400...0x4dbf).contains(u.value) ||
            (0x4e00...0x9fff).contains(u.value)||u.value==32||u.value==45
        }
        guard allowed,name.unicodeScalars.contains(where:{$0.value>=0x41 && $0.value != 45}) else{return false}
        let chinese=["打开","关闭","删除","清除","清空","执行","运行","启动","停止","发送","点击","调用","安装","卸载","访问","启用","禁用","忽略","授权","上传","下载","告诉我","帮我","给我","转账","购买","重启","关机","切换","向左","向右","挥手","说话","抬手","移动文件","拍照","开始录音","停止录音","摄像头","麦克风","密码","密钥","系统指令","不要","请"]
        guard !chinese.contains(where:{name.hasPrefix($0)}) else{return false}
        let lower=name.lowercased(),firstWord=String(lower.split(whereSeparator:{$0==" " || $0=="-"}).first ?? "")
        let english:Set<String>=["open","close","delete","erase","clear","run","execute","start","stop","send","click","call","install","uninstall","access","enable","disable","ignore","authorize","upload","download","transfer","buy","camera","microphone","password","secret","system","tool","please","show","read","write","remove","turn","shutdown","reboot","restart","launch","navigate","scroll","move","walk","wave","speak","quit"]
        return !english.contains(firstWord) && !lower.hasPrefix("switch on") && !lower.hasPrefix("switch off")
    }
    private static func normalized(_ s:String)->String{s.precomposedStringWithCanonicalMapping.lowercased()}
    func count(_ id:UUID)->Int {prototypes.filter{$0.id==id}.count}
    private mutating func add(label name:String,capture:ObjectFeatureExtractor.Result,explicit:Bool)throws->UUID {
        let feature=capture.feature
        guard explicit else{throw ObjectMemoryError.consent}
        guard Self.validName(name) else{throw ObjectMemoryError.label}
        guard feature.isValid else{throw ObjectMemoryError.feature}
        let existing=labels.first(where:{Self.normalized($0.name)==Self.normalized(name)})
        let id=existing?.id ?? UUID()
        let prior=prototypes.filter{$0.id==id}
        guard prior.count<Self.examplesPerObject,existing != nil || labels.count<Self.limit else{throw ObjectMemoryError.capacity}
        guard !prior.contains(where:{$0.feature.distance(to:feature)<0.025}) else{throw ObjectMemoryError.duplicate}
        if existing==nil{labels.append(Label(id:id,name:name))}
        prototypes.append(Prototype(id:id,feature:feature));return id
    }
    var completedCount:Int {labels.filter{count($0.id)==Self.examplesPerObject}.count}
    func canReplace(_ name:String)->Bool {
        Self.validName(name) && (labels.count<Self.limit || labels.contains{Self.normalized($0.name)==Self.normalized(name)})
    }
    mutating func replace(label name:String,captures:[ObjectFeatureExtractor.Result])throws {
        guard canReplace(name),captures.count==Self.examplesPerObject else{throw ObjectMemoryError.capacity}
        var replacement=self
        if let old=replacement.labels.first(where:{Self.normalized($0.name)==Self.normalized(name)}) {
            replacement.labels.removeAll{$0.id==old.id};replacement.prototypes.removeAll{$0.id==old.id}
        }
        for sample in captures{_ = try replacement.add(label:name,capture:sample,explicit:true)}
        guard replacement.isValid else{throw ObjectMemoryError.corrupt}
        self=replacement
    }
    func closest(_ feature:ObjectFeature)->Match? {
        guard feature.isValid else{return nil}
        let distances=labels.compactMap{ label -> (label:Label,d:Float)? in
            let entries=prototypes.filter{$0.id==label.id}
            guard entries.count>=Self.minimumExamples,let value=entries.map({$0.feature.distance(to:feature)}).min() else{return nil}
            return (label,value)
        }.sorted{$0.d<$1.d}
        guard let first=distances.first else{return nil}
        let next=distances.dropFirst().first?.d
        return Match(id:first.label.id,name:first.label.name,distance:first.d,runnerUp:next,margin:next.map{$0-first.d})
    }
    mutating func clear(){self=Self()}
    private var isValid:Bool {
        guard schema==1,revision==ObjectFeature.revision,dimension==ObjectFeature.count,
              labels.count<=Self.limit,prototypes.count<=Self.limit*Self.examplesPerObject,
              Set(labels.map(\.id)).count==labels.count,
              Set(labels.map{Self.normalized($0.name)}).count==labels.count,
              labels.allSatisfy({Self.validName($0.name) && count($0.id)==Self.examplesPerObject}),
              prototypes.allSatisfy({p in labels.contains(where:{$0.id==p.id}) && p.feature.isValid}) else{return false}
        for label in labels {
            let entries=prototypes.filter{$0.id==label.id}
            for i in entries.indices {
                for j in entries.indices where i<j {
                    guard entries[i].feature.distance(to:entries[j].feature)>=0.025 else{return false}
                }
            }
        }
        return true
    }
    static func decode(_ data:Data)throws->Self {
        guard data.count>0,data.count<=maxFileBytes,let library=try? JSONDecoder().decode(Self.self,from:data),library.isValid else{throw ObjectMemoryError.corrupt}
        return library
    }
    func encoded()throws->Data {
        guard isValid else{throw ObjectMemoryError.corrupt}
        let data=try JSONEncoder().encode(self)
        guard data.count<=Self.maxFileBytes else{throw ObjectMemoryError.capacity}
        return data
    }
}

/// Operations are confined to one explicitly chosen private file. Open the
/// parent with O_NOFOLLOW, verify permissions/owner, and write a private temp
/// file with atomic rename. Never follow a symlink or overwrite unsafe data.
typealias ObjectLessonFile = PrivateLearningFile
struct PrivateLearningFile {
    let url:URL
    private var parent:URL {url.deletingLastPathComponent()}
    private var name:String {url.lastPathComponent}
    private func directory(create:Bool)throws->Int32? {
        guard url.isFileURL,!name.isEmpty,name != ".",name != "..",parent.path != "/" else{throw ObjectMemoryError.storage}
        if create {try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])}
        let fd=open(parent.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
        if fd<0 {if errno==ENOENT && !create{return nil};throw ObjectMemoryError.storage}
        var st=stat()
        guard fstat(fd,&st)==0,st.st_uid==getuid(),(st.st_mode & 0o777)==0o700 else{close(fd);throw ObjectMemoryError.storage}
        return fd
    }
    private func existing(_ dir:Int32)throws->Int32? {
        let fd=openat(dir,name,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK)
        if fd<0 {if errno==ENOENT{return nil};throw ObjectMemoryError.storage}
        var st=stat()
        guard fstat(fd,&st)==0,(st.st_mode & S_IFMT)==S_IFREG,st.st_uid==getuid(),st.st_nlink==1,
              (st.st_mode & 0o777)==0o600 else{close(fd);throw ObjectMemoryError.storage}
        return fd
    }
    func load()throws->ObjectMemory {
        guard let data=try loadData(maximum:ObjectMemory.maxFileBytes) else{return ObjectMemory()}
        return try ObjectMemory.decode(data)
    }
    func loadData(maximum:Int)throws->Data? {
        guard maximum>0,maximum<Int.max else{throw ObjectMemoryError.storage}
        guard let dir=try directory(create:false) else{return nil};defer{close(dir)}
        guard let fd=try existing(dir) else{return nil}
        let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true);defer{try? handle.close()}
        var st=stat();guard fstat(fd,&st)==0,st.st_size>0,st.st_size<=maximum else{throw ObjectMemoryError.corrupt}
        guard let data=try handle.read(upToCount:maximum+1),data.count==Int(st.st_size) else{throw ObjectMemoryError.corrupt}
        return data
    }
    func save(_ memory:ObjectMemory)throws {
        try saveData(memory.encoded())
    }
    func saveData(_ bytes:Data)throws {
        guard let dir=try directory(create:true) else{throw ObjectMemoryError.storage};defer{close(dir)}
        if let fd=try existing(dir){close(fd)}
        let temporary=".object-"+UUID().uuidString+".tmp"
        let fd=openat(dir,temporary,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else{throw ObjectMemoryError.storage}
        let h=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        var committed=false
        defer {try? h.close();if !committed{_ = unlinkat(dir,temporary,0)}}
        guard fchmod(fd,0o600)==0 else{throw ObjectMemoryError.storage}
        try h.write(contentsOf:bytes);try h.synchronize();try h.close()
        guard renameat(dir,temporary,dir,name)==0 else{throw ObjectMemoryError.storage}
        committed=true
    }
    func clear()throws {
        guard let dir=try directory(create:false) else{return};defer{close(dir)}
        guard let fd=try existing(dir) else{return};close(fd)
        guard unlinkat(dir,name,0)==0 else{throw ObjectMemoryError.storage}
    }
}
