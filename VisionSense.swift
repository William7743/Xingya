import AppKit
import AVFoundation
import Vision
import CoreVideo
import CoreImage
import ImageIO

/// Coarse, local hand poses. Gesture estimates are independent of identity.
enum VisionHandGesture: String, Equatable {
    case openPalm, fist, point, peace

    var message: String {
        switch self {
        case .openPalm: return "张掌"
        case .fist: return "握拳"
        case .point: return "伸食指"
        case .peace: return "比耶"
        }
    }
}

/// A coarse whole-frame label drawn exclusively from the public allowlist.
struct VisionSceneLabel: Equatable {
    let identifier: String
    let label: String
    let confidence: Double
}

/// A single observation in the original, unmirrored camera coordinates.
/// The face rectangle is normalized to the image, with origin at lower left.
/// Pose angles follow Vision's convention (radians). All scalar expression
/// and gesture estimates are geometric proxies and carry no identity.
struct VisionSample {
    let timestamp: TimeInterval
    let faceCount: Int
    let face: CGRect?
    let faceConfidence: Double
    let yaw: Double?
    let pitch: Double?
    let roll: Double?
    let faceScale: Double?
    let approaching: Double
    let smile: Double?
    let mouthOpen: Double?
    let speechActivity: Double?
    let handCount: Int
    let handGesture: VisionHandGesture?
    let handConfidence: Double
    let handAvailable: Bool
    var sceneLabels: [VisionSceneLabel] = []
    var sceneTimestamp: TimeInterval? = nil
    // Set only once per independent hand request, never for cached results.
    var handUpdated=false
    var handShape:GestureCode?=nil
    // Index fingertip only on a fresh, one-hand Vision result. No identity or pixels.
    var indexTip:CGPoint?=nil
}

private func unitVision(_ value: Double) -> Double { max(0, min(1, value)) }
private func visionDistance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double(a.x - b.x), Double(a.y - b.y)) }

/// Fast attention cue from a tiny grid of luminance statistics. Direction is
/// the horizontal center of changed pixels in the unmirrored image, rather
/// than a velocity estimate. Isolated changes and global exposure shifts are
/// suppressed before computing energy. The grid never leaves this object.
struct VisionMotionAnalyzer {
    static let columns = 48
    static let rows = 36
    private static let interval = 0.05
    private var nextTime = -Double.infinity
    private var lastTime = -Double.infinity
    private var previous: [UInt8]?

    mutating func analyze(_ pixel: CVPixelBuffer, at timestamp: TimeInterval) -> (Float, Float)? {
        guard timestamp >= nextTime - 0.002 else { return nil }
        guard CVPixelBufferLockBaseAddress(pixel, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
        let planar = CVPixelBufferGetPlaneCount(pixel) > 0
        let width = planar ? CVPixelBufferGetWidthOfPlane(pixel, 0) : CVPixelBufferGetWidth(pixel)
        let height = planar ? CVPixelBufferGetHeightOfPlane(pixel, 0) : CVPixelBufferGetHeight(pixel)
        let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(pixel, 0) : CVPixelBufferGetBytesPerRow(pixel)
        let raw = planar ? CVPixelBufferGetBaseAddressOfPlane(pixel, 0) : CVPixelBufferGetBaseAddress(pixel)
        guard let bytes = raw?.assumingMemoryBound(to: UInt8.self), width >= Self.columns, height >= Self.rows else { return nil }
        let format = CVPixelBufferGetPixelFormatType(pixel)
        let grayscale = format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
            format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || format == kCVPixelFormatType_OneComponent8
        guard grayscale || format == kCVPixelFormatType_32BGRA else { return nil }
        let step = grayscale ? 1 : 4
        var grid = [UInt8](repeating: 0, count: Self.columns * Self.rows)
        for row in 0..<Self.rows {
            let y0 = (row * height + height / 4) / Self.rows
            let y1 = (row * height + height * 3 / 4) / Self.rows
            for column in 0..<Self.columns {
                let x0 = (column * width + width / 4) / Self.columns
                let x1 = (column * width + width * 3 / 4) / Self.columns
                let i0 = y0 * stride + x0 * step, i1 = y0 * stride + x1 * step
                let i2 = y1 * stride + x0 * step, i3 = y1 * stride + x1 * step
                func luma(_ index: Int) -> Int {
                    if grayscale { return Int(bytes[index]) }
                    return (19 * Int(bytes[index]) + 183 * Int(bytes[index+1]) + 54 * Int(bytes[index+2])) >> 8
                }
                grid[row * Self.columns + column] = UInt8((luma(i0) + luma(i1) + luma(i2) + luma(i3)) / 4)
            }
        }
        return update(grid, at: timestamp)
    }

    mutating func update(_ grid: [UInt8], at timestamp: TimeInterval) -> (Float, Float)? {
        guard grid.count == Self.columns * Self.rows, timestamp >= nextTime - 0.002 else { return nil }
        let prior = previous
        let gap = timestamp - lastTime
        previous = grid; lastTime = timestamp
        if !nextTime.isFinite || timestamp - nextTime > Self.interval { nextTime = timestamp + Self.interval }
        else { nextTime += Self.interval }
        guard let prior = prior, gap > 0, gap < 0.3 else { return (0, 0) }

        var sumA: Float = 0, sumB: Float = 0, aa: Float = 0, ab: Float = 0, bb: Float = 0
        for index in grid.indices {
            let a = Float(prior[index]), b = Float(grid[index])
            sumA += a; sumB += b; aa += a*a; ab += a*b; bb += b*b
        }
        let count = Float(grid.count), meanA = sumA/count, meanB = sumB/count
        let varA = max(0, aa/count - meanA*meanA), varB = max(0, bb/count - meanB*meanB)
        let covariance = ab/count - meanA*meanB
        let correlation = covariance / max(1, sqrt(varA*varB))
        let gain = varA > 150 && correlation > 0.93 ? max(0.65,min(1.45,covariance/varA)) : 1

        // Median signed residual is robust to an object entering one side of
        // the frame, unlike subtracting the potentially shifted mean.
        var histogram = [Int](repeating: 0, count: 1025)
        var changes = [Float](repeating: 0, count: grid.count)
        for index in grid.indices {
            let residual = Float(grid[index]) - gain*Float(prior[index])
            changes[index] = residual
            histogram[max(0,min(1024,Int(residual.rounded()) + 512))] += 1
        }
        var accumulated = 0, bias: Float = 0
        for (index, frequency) in histogram.enumerated() {
            accumulated += frequency
            if accumulated >= grid.count/2 { bias = Float(index-512); break }
        }
        for index in changes.indices { changes[index] = max(0,abs(changes[index]-bias)-12) }
        var total: Float = 0, horizontal: Float = 0, cells = 0
        for y in 1..<(Self.rows-1) {
            for x in 1..<(Self.columns-1) {
                let index = y*Self.columns+x
                let weight = changes[index]
                guard weight > 0 else { continue }
                let neighbors = (changes[index-1] > 0 ? 1 : 0) + (changes[index+1] > 0 ? 1 : 0) +
                    (changes[index-Self.columns] > 0 ? 1 : 0) + (changes[index+Self.columns] > 0 ? 1 : 0)
                guard neighbors >= 2 else { continue }
                total += min(80,weight)
                horizontal += min(80,weight)*(2*Float(x)/Float(Self.columns-1)-1)
                cells += 1
            }
        }
        guard cells >= 6, total > count*0.32 else { return (0,0) }
        return (max(-1,min(1,horizontal/total)), min(1,total/(count*18)))
    }
}

// Geometry and temporal state are also used by the offline tests. No raw
// image, identifier, embedding, or historical frame is kept in this state.
struct VisionFaceGeometry {
    let box: CGRect
    let confidence: Double
    let yaw: Double?
    let pitch: Double?
    let roll: Double?
    let smile: Double?
    let mouthOpen: Double?

    static func expression(outer: [CGPoint], inner: [CGPoint], eyes: (CGPoint, CGPoint)?) -> (smile: Double?, open: Double?) {
        guard outer.count >= 6, let left = outer.min(by: { $0.x < $1.x }),
              let right = outer.max(by: { $0.x < $1.x }) else { return (nil, nil) }
        let width = Double(right.x - left.x)
        guard width > 0.00001 else { return (nil, nil) }
        let centerX = (left.x + right.x) * 0.5
        let middle = outer.filter { abs($0.x - centerX) < CGFloat(width) * 0.22 }
        let cornerY = Double(left.y + right.y) * 0.5
        var smile: Double? = nil
        if !middle.isEmpty {
            let centerY = middle.reduce(0.0) { $0 + Double($1.y) } / Double(middle.count)
            let curve = unitVision(((cornerY - centerY) / width - 0.012) / 0.11)
            let widthSignal: Double
            if let eyes = eyes, visionDistance(eyes.0, eyes.1) > 0.00001 {
                widthSignal = unitVision((width / visionDistance(eyes.0, eyes.1) - 0.65) / 0.34)
            } else { widthSignal = curve }
            smile = unitVision(curve * 0.8 + widthSignal * 0.2)
        }
        let open: Double?
        if inner.count >= 4, let low = inner.map(\.y).min(), let high = inner.map(\.y).max() {
            open = unitVision((Double(high - low) / width - 0.015) / 0.33)
        } else { open = nil }
        return (smile, open)
    }
}

struct VisionFaceDynamics {
    private var previous: VisionFaceGeometry?
    private var previousTime: TimeInterval?
    private var motion: Double = 0
    private var lips: Double = 0

    mutating func update(_ face: VisionFaceGeometry?, at timestamp: TimeInterval) -> (approach: Double, speech: Double?) {
        guard let face = face else {
            previous = nil; previousTime = nil; motion = 0; lips = 0
            return (0, nil)
        }
        defer { previous = face; previousTime = timestamp }
        guard let last = previous, let lastTime = previousTime else {
            return (0, face.mouthOpen == nil ? nil : 0)
        }
        let dt = timestamp - lastTime
        let area = Double(face.box.width * face.box.height)
        let priorArea = Double(last.box.width * last.box.height)
        let offset = visionDistance(CGPoint(x: face.box.midX, y: face.box.midY), CGPoint(x: last.box.midX, y: last.box.midY))
        let overlap = face.box.intersection(last.box)
        let overlapArea = overlap.isNull ? 0 : Double(overlap.width * overlap.height)
        guard dt > 0.03, dt < 0.8, area > 0, priorArea > 0,
              offset < 0.25, overlapArea / min(area, priorArea) > 0.35 else {
            motion = 0; lips = 0
            return (0, face.mouthOpen == nil ? nil : 0)
        }
        let speed = log(sqrt(area / priorArea)) / dt
        let adjusted = max(0, abs(speed) - 0.07) / 0.8
        let approach = min(1, adjusted) * (speed < 0 ? -1 : 1)
        let alpha = 1 - exp(-dt / 0.25)
        motion += (approach - motion) * alpha
        var speech: Double? = nil
        if let open = face.mouthOpen, let lastOpen = last.mouthOpen {
            let yawChange = abs((face.yaw ?? 0) - (last.yaw ?? 0))
            let pitchChange = abs((face.pitch ?? 0) - (last.pitch ?? 0))
            let poseQuality = 1 - unitVision(max(yawChange, pitchChange) / 0.32)
            let activity = unitVision(max(0, abs(open - lastOpen) - 0.035) / dt / 1.6) * poseQuality
            lips = max(activity * 0.9, lips * exp(-dt / 0.4))
            speech = lips
        } else { lips = 0 }
        return (motion, speech)
    }
}

struct VisionHandPoint {
    let point: CGPoint
    let confidence: Double
}

struct VisionHandGeometry {
    typealias Joint = VNHumanHandPoseObservation.JointName
    private enum Finger { case extended, folded, unclear }

    static func classify(_ points: [Joint: VisionHandPoint]) -> (VisionHandGesture?, Double) {
        guard let wrist = points[.wrist], let palm = points[.middleMCP],
              wrist.confidence >= 0.4, palm.confidence >= 0.4 else { return (nil, 0) }
        let palmLength = visionDistance(wrist.point, palm.point)
        guard palmLength > 0.012 else { return (nil, 0) }
        let joints: [(Joint, Joint, Joint)] = [(.indexMCP, .indexPIP, .indexTip),
             (.middleMCP, .middlePIP, .middleTip), (.ringMCP, .ringPIP, .ringTip),
             (.littleMCP, .littlePIP, .littleTip)]
        var fingers: [Finger] = []
        var confidence = min(wrist.confidence, palm.confidence)
        for (baseKey, bendKey, tipKey) in joints {
            guard let base = points[baseKey], let bend = points[bendKey], let tip = points[tipKey],
                  min(base.confidence, bend.confidence, tip.confidence) >= 0.4 else { return (nil, 0) }
            confidence = min(confidence, base.confidence, bend.confidence, tip.confidence)
            let u = CGPoint(x: bend.point.x - base.point.x, y: bend.point.y - base.point.y)
            let v = CGPoint(x: tip.point.x - bend.point.x, y: tip.point.y - bend.point.y)
            let length = hypot(Double(u.x), Double(u.y)) * hypot(Double(v.x), Double(v.y))
            guard length > 0.00001 else { return (nil, 0) }
            let cosAngle = Double(u.x * v.x + u.y * v.y) / length
            let reach = visionDistance(wrist.point, tip.point) / palmLength
            let bendReach = visionDistance(wrist.point, bend.point) / palmLength
            if cosAngle > 0.55 && reach > bendReach + 0.14 { fingers.append(.extended) }
            else if cosAngle < 0.35 && reach < bendReach + 0.18 { fingers.append(.folded) }
            else { fingers.append(.unclear) }
        }
        let gesture: VisionHandGesture?
        switch fingers {
        case [.extended, .extended, .extended, .extended]:
            if let thumb = points[.thumbTip], thumb.confidence >= 0.4,
               visionDistance(thumb.point, palm.point) / palmLength > 0.48 {
                gesture = .openPalm; confidence = min(confidence, thumb.confidence)
            } else { gesture = nil }
        case [.folded, .folded, .folded, .folded]:
            if let thumb = points[.thumbTip], thumb.confidence >= 0.4,
               visionDistance(thumb.point, palm.point) / palmLength > 0.8 { gesture = nil }
            else { gesture = .fist }
        case [.extended, .folded, .folded, .folded]: gesture = .point
        case [.extended, .extended, .folded, .folded]: gesture = .peace
        default: gesture = nil
        }
        return (gesture, gesture == nil ? 0 : confidence)
    }
}

/// Vision requests are confined to one frame queue. The face pass runs at up
/// to 5 Hz, the more costly two-hand pass up to 1.5 Hz. No frame is retained.
final class VisionFrameAnalyzer {
    private let faceRequest = VNDetectFaceRectanglesRequest()
    private let landmarkRequest = VNDetectFaceLandmarksRequest()
    private let handRequest = VNDetectHumanHandPoseRequest()
    var trackingFingertip=false
    var watchingSequence=false
    private var dynamics = VisionFaceDynamics()
    private var lastFaceTime = -Double.infinity
    private var lastHandTime = -Double.infinity
    private var handFailures = 0
    private var handsObserved = false
    private var handCount = 0
    private var handGesture: VisionHandGesture?
    private var handConfidence = 0.0

    init() {
        faceRequest.revision = VNDetectFaceRectanglesRequestRevision3
        landmarkRequest.revision = VNDetectFaceLandmarksRequestRevision3
        handRequest.maximumHandCount = 2
        faceRequest.preferBackgroundProcessing = true
        landmarkRequest.preferBackgroundProcessing = true
        handRequest.preferBackgroundProcessing = true
    }

    func analyze(_ pixelBuffer: CVPixelBuffer, at timestamp: TimeInterval) throws -> VisionSample? {
        guard timestamp - lastFaceTime >= (trackingFingertip ? 0.102:0.2) else { return nil }
        guard CVPixelBufferGetHeight(pixelBuffer) > 0 else { return nil }
        let aspect = Double(CVPixelBufferGetWidth(pixelBuffer)) / Double(CVPixelBufferGetHeight(pixelBuffer))
        return try analyze(VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:]), aspect: aspect, at: timestamp)
    }

    // The test route sends a synthetic image through the same Vision requests.
    func analyze(_ image: CGImage, at timestamp: TimeInterval) throws -> VisionSample? {
        guard timestamp - lastFaceTime >= 0.2, image.height > 0 else { return nil }
        return try analyze(VNImageRequestHandler(cgImage: image, orientation: .up, options: [:]), aspect: Double(image.width) / Double(image.height), at: timestamp)
    }

    private func analyze(_ handler: VNImageRequestHandler, aspect: Double, at timestamp: TimeInterval) throws -> VisionSample {
        lastFaceTime = timestamp
        try handler.perform([faceRequest])
        let faces = (faceRequest.results ?? []).filter { $0.confidence >= 0.45 && $0.boundingBox.width > 0 && $0.boundingBox.height > 0 }
        let primary = faces.max { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }
        let geometry = primary.map { observation -> VisionFaceGeometry in
            let yaw = observation.yaw?.doubleValue, pitch = observation.pitch?.doubleValue
            var expression: (smile: Double?, open: Double?) = (nil, nil)
            if abs(yaw ?? 0) < 0.9, abs(pitch ?? 0) < 0.75 {
                landmarkRequest.inputFaceObservations = [observation]
                defer { landmarkRequest.inputFaceObservations = nil }
                do {
                    try handler.perform([landmarkRequest])
                    if let landmarks = landmarkRequest.results?.first?.landmarks {
                        func points(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
                            (region?.normalizedPoints ?? []).map {
                                CGPoint(x: $0.x * observation.boundingBox.width * aspect, y: $0.y * observation.boundingBox.height)
                            }
                        }
                        func center(_ region: VNFaceLandmarkRegion2D?) -> CGPoint? {
                            let p = points(region)
                            guard !p.isEmpty else { return nil }
                            return CGPoint(x: p.reduce(0) { $0 + $1.x } / CGFloat(p.count), y: p.reduce(0) { $0 + $1.y } / CGFloat(p.count))
                        }
                        let eyes: (CGPoint, CGPoint)?
                        if let left = center(landmarks.leftEye), let right = center(landmarks.rightEye) { eyes = (left, right) }
                        else { eyes = nil }
                        expression = VisionFaceGeometry.expression(outer: points(landmarks.outerLips), inner: points(landmarks.innerLips), eyes: eyes)
                    }
                } catch { /* face box and pose remain useful without landmarks */ }
            }
            return VisionFaceGeometry(box: observation.boundingBox, confidence: Double(observation.confidence), yaw: yaw, pitch: pitch, roll: observation.roll?.doubleValue, smile: expression.smile, mouthOpen: expression.open)
        }
        let movement = dynamics.update(geometry, at: timestamp)
        var handUpdated=false
        var handShape:GestureCode?
        var tip:CGPoint?
        // Publish face information before the hand model's initial loading.
        if !lastHandTime.isFinite { lastHandTime = timestamp }
        if timestamp - lastHandTime >= (trackingFingertip ? 0.10:(watchingSequence ? 0.198:0.66)), handFailures < 3 {
            lastHandTime = timestamp
            handCount = 0; handGesture = nil; handConfidence = 0
            do {
                try handler.perform([handRequest])
                handFailures = 0
                handsObserved = true
                let hands = handRequest.results ?? []
                handCount = hands.count;handUpdated=true
                for hand in hands {
                    guard let joints = try? hand.recognizedPoints(.all) else { continue }
                    let points = joints.mapValues { VisionHandPoint(point: CGPoint(x: $0.location.x * aspect, y: $0.location.y), confidence: Double($0.confidence)) }
                    if hands.count==1 {
                        handShape=GestureCode.read(points)
                        if trackingFingertip,let finger=joints[.indexTip],finger.confidence>=0.48 {
                            tip=finger.location
                        }
                    }
                    let (gesture, confidence) = VisionHandGeometry.classify(points)
                    if confidence > handConfidence { handGesture = gesture; handConfidence = confidence }
                }
            } catch { handFailures += 1; handsObserved = false }
        }
        if timestamp - lastHandTime > 0.85 { handCount = 0; handGesture = nil; handConfidence = 0; handsObserved = false }
        return VisionSample(timestamp: timestamp, faceCount: faces.count, face: geometry?.box,
                faceConfidence: geometry?.confidence ?? 0, yaw: geometry?.yaw, pitch: geometry?.pitch, roll: geometry?.roll,
                faceScale: geometry.map { sqrt(Double($0.box.width * $0.box.height)) }, approaching: movement.approach,
                smile: geometry?.smile, mouthOpen: geometry?.mouthOpen, speechActivity: movement.speech,
                handCount: handCount, handGesture: handGesture, handConfidence: handConfidence, handAvailable: handsObserved, handUpdated:handUpdated,handShape:handShape,indexTip:tip)
    }
}

/// Vision's general image classifier is used only to estimate a few generic
/// objects or scenes. The raw taxonomy is never exposed to the application.
final class VisionSceneClassifier {
    static let allowed: [String: (identifier: String, label: String)] = {
        let categories: [(String, String, [String])] = [
            ("cup", "杯子", ["cup", "mug", "coffee_cup", "teacup", "drinking_cup", "drinking_glass"]),
            ("bottle", "瓶子", ["bottle", "water_bottle", "glass_bottle", "plastic_bottle"]),
            ("bowl", "碗", ["bowl"]), ("plate", "盘子", ["plate", "dish"]),
            ("chair", "椅子", ["chair", "armchair", "chair_other", "folding_chair", "swivel_chair", "office_chair", "rocking_chair"]),
            ("sofa", "沙发", ["sofa", "couch"]), ("table", "桌子", ["table", "desk", "coffee_table", "dining_table"]),
            ("computer", "电脑", ["computer", "laptop", "desktop_computer", "notebook_computer", "personal_computer"]),
            ("monitor", "显示器", ["monitor", "computer_monitor", "display_monitor"]),
            ("keyboard", "键盘", ["keyboard", "computer_keyboard"]), ("mouse", "鼠标", ["computer_mouse"]),
            ("headphones", "耳机", ["headphones", "headset", "earphones"]),
            ("book", "书", ["book", "books"]), ("pen", "笔", ["pen", "pencil"]),
            ("lamp", "台灯", ["lamp", "desk_lamp", "table_lamp"]), ("clock", "时钟", ["clock", "wall_clock", "alarm_clock"]),
            ("shelf", "书架", ["bookshelf", "bookcase", "shelf", "shelving"]),
            ("plant", "植物", ["plant", "decorative_plant", "houseplant", "potted_plant", "flowerpot"]),
            ("vase", "花瓶", ["vase"]), ("flower", "花", ["flower", "flowers"]),
            ("window", "窗户", ["window"]), ("door", "门", ["door"]),
            ("refrigerator", "冰箱", ["refrigerator", "fridge"]), ("microwave", "微波炉", ["microwave", "microwave_oven"]),
            ("bicycle", "自行车", ["bicycle", "bike"]), ("car", "汽车", ["car", "automobile"]),
            ("bus", "公交车", ["bus"]), ("train", "火车", ["train"]),
            ("tree", "树", ["tree", "trees", "maple_tree", "oak_tree", "palm_tree"]), ("sky", "天空", ["sky", "blue_sky", "night_sky"]),
            ("mountain", "山", ["mountain", "mountains"]), ("river", "河流", ["river"]),
            ("garden", "花园", ["garden", "park"]), ("street", "街道", ["street", "road"]),
            ("kitchen", "厨房", ["kitchen", "kitchen_room"]), ("office", "办公环境", ["office", "office_space"]),
            ("living_room", "客厅", ["living_room"]), ("room", "室内", ["interior_room"]), ("outdoor", "室外", ["outdoor"])
        ]
        var result: [String: (identifier: String, label: String)] = [:]
        for (identifier, label, aliases) in categories {
            for alias in aliases { result[alias] = (identifier, label) }
        }
        return result
    }()

    static func filtered(_ observations: [(String, Double)]) -> [VisionSceneLabel] {
        var seen = Set<String>()
        var labels: [VisionSceneLabel] = []
        let confident = observations.filter { $0.1.isFinite && (0.65...1).contains($0.1) }
        for (raw, confidence) in confident.sorted(by: { $0.1 > $1.1 }) {
            guard let item = allowed[raw.lowercased()], seen.insert(item.identifier).inserted else { continue }
            labels.append(VisionSceneLabel(identifier: item.identifier, label: item.label, confidence: confidence))
            if labels.count == 3 { break }
        }
        return labels
    }

    func analyze(_ image: CGImage) throws -> [VisionSceneLabel] {
        let request = VNClassifyImageRequest()
        request.preferBackgroundProcessing = true
        try VNImageRequestHandler(cgImage: image, orientation: .up, options: [:]).perform([request])
        return Self.filtered((request.results ?? []).map { ($0.identifier, Double($0.confidence)) })
    }
}

/// A single optional thumbnail can be classified in parallel with face/hand
/// analysis. It is downsampled in memory, never queued behind another image,
/// and discarded immediately after classification. Only allowed scalar labels
/// remain, briefly, for inclusion in the next fresh perception sample.
private final class VisionSceneWorker {
    private let queue = DispatchQueue(label: "local.xingya.camera-scene", qos: .background)
    private let lock = NSLock()
    private let preparation: TeachingWarmup
    private var enabled: Bool
    private var generation = 0
    private var busy = false
    private var nextAttempt = 0.0
    private var result: (labels: [VisionSceneLabel], time: TimeInterval)?
    private lazy var context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    private var classifier: VisionSceneClassifier?

    init(enabled: Bool, preparation: TeachingWarmup) {
        self.enabled = enabled; self.preparation = preparation
    }

    func setEnabled(_ value: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard enabled != value else { return }
        enabled = value; generation += 1; result = nil; nextAttempt = 0
    }

    func snapshot(at timestamp: TimeInterval) -> (labels: [VisionSceneLabel], time: TimeInterval?) {
        lock.lock(); defer { lock.unlock() }
        guard enabled, let result = result, timestamp - result.time <= 12 else { return ([], nil) }
        return (result.labels, result.time)
    }

    func offer(_ pixel: CVPixelBuffer, at timestamp: TimeInterval, frameCost: TimeInterval) {
        guard frameCost < 0.18 else { return }
        let thermal = ProcessInfo.processInfo.thermalState
        guard thermal == .nominal || thermal == .fair else { return }
        lock.lock()
        guard enabled, !busy, timestamp >= nextAttempt, preparation.acquireScene() else { lock.unlock(); return }
        busy = true; nextAttempt = timestamp + 4
        let token = generation
        lock.unlock()

        let ci = CIImage(cvPixelBuffer: pixel)
        let size = max(ci.extent.width, ci.extent.height)
        guard size > 0 else { complete(nil, token: token, timestamp: timestamp); return }
        let scale = min(1, 224 / size)
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let thumbnail = context.createCGImage(scaled, from: scaled.extent.integral) else {
            complete(nil, token: token, timestamp: timestamp); return
        }
        // The one scene lease is released on every completion path, even if
        // its owning capture worker has been stopped in the meantime.
        queue.async { [self] in
            self.lock.lock()
            let current = self.enabled && self.generation == token
            self.lock.unlock()
            guard current else { self.complete(nil, token: token, timestamp: timestamp); return }
            if self.classifier == nil { self.classifier = VisionSceneClassifier() }
            let labels = autoreleasepool { try? self.classifier?.analyze(thumbnail) }
            self.complete(labels ?? nil, token: token, timestamp: timestamp)
        }
    }

    private func complete(_ labels: [VisionSceneLabel]?, token: Int, timestamp: TimeInterval) {
        lock.lock(); defer { lock.unlock(); preparation.releaseScene() }
        busy = false
        guard enabled, generation == token else { return }
        let now = ProcessInfo.processInfo.systemUptime
        nextAttempt = now + 4
        if let labels = labels, now - timestamp < 12 { result = (labels, timestamp) }
        else { result = nil }
    }
}

/// The optional camera is controlled on the AppKit main thread. Creating this
/// object only installs sleep notifications. Permission and hardware access
/// occur exclusively after start(). No image leaves the camera delegate.
final class VisionSense {
    enum Status: Equatable {
        case off, requestingPermission, starting, running, denied
        case unavailable(String), interrupted(String)

        var message: String {
            switch self {
            case .off: return "摄像头已关闭"
            case .requestingPermission: return "等待摄像头授权"
            case .starting: return "正在连接摄像头"
            case .running: return "外部视觉 · 本机感知中"
            case .denied: return "摄像头未授权"
            case .unavailable(let detail): return "摄像头不可用 · " + detail
            case .interrupted(let detail): return "摄像头暂停 · " + detail
            }
        }
    }

    private(set) var status: Status = .off
    private(set) var active = false
    private(set) var enabled = false
    var gameSequenceEnabled=false {
        didSet {precondition(Thread.isMainThread);worker?.setSequence(sequenceEnabled || gameSequenceEnabled)}
    }
    var sequenceEnabled=false {
        didSet {precondition(Thread.isMainThread);worker?.setSequence(sequenceEnabled || gameSequenceEnabled)}
    }
    var followFingertip=false {
        didSet {precondition(Thread.isMainThread);worker?.setFingertip(followFingertip)}
    }
    var sceneEnabled = true {
        didSet {
            precondition(Thread.isMainThread)
            worker?.setSceneEnabled(sceneEnabled)
        }
    }
    var onStatus: ((Status) -> Void)?
    var onSample: ((VisionSample) -> Void)?
    // Installed once, before camera start. The receiver decides whether an
    // explicit visual lesson needs exclusive access to the current pixel.
    var onObjectFrame: ((CVPixelBuffer,TimeInterval,Bool)->Bool)?
    // Purely optional model preparation. Accessing this switch or requesting
    // preparation does not call start(), authorize() or any capture API.
    var teachingPrewarmEnabled = false {
        didSet {
            precondition(Thread.isMainThread)
            preparation.setEnabled(teachingPrewarmEnabled)
            if teachingPrewarmEnabled, onTeachingFrame != nil { preparation.request(manual:false,refreshReady:true) }
        }
    }
    var teachingPreparationState: TeachingWarmup.State { preparation.state }
    var onTeachingPreparation: ((TeachingWarmup.State) -> Void)?
    private lazy var preparation=TeachingWarmup(onState:{ [weak self] state in
        self?.onTeachingPreparation?(state)
    })

    /// An explicit preparation button can call this while the camera is off.
    /// General camera users keep their existing perception without interruption;
    /// an explicitly enabled teaching lesson can prepare after generic work drains.
    @discardableResult func prepareTeachingModel()->Bool{
        precondition(Thread.isMainThread)
        guard teachingPrewarmEnabled, !enabled || onTeachingFrame != nil else{return false}
        return preparation.request(manual:true)
    }

    func cancelTeachingPreparation(){
        precondition(Thread.isMainThread)
        preparation.cancelPreparation()
    }

    // Teaching is always opt-in. Only the bounded shoulder, elbow, wrist and
    // hip observations reach the UI. Video buffers never cross this boundary.
    var onTeachingFrame: ((ImitationObservationFrame) -> Void)? {
        didSet {
            precondition(Thread.isMainThread)
            if onTeachingFrame != nil && teachingPrewarmEnabled { preparation.request(manual:false,refreshReady:oldValue == nil) }
            else if onTeachingFrame == nil { preparation.cancelLesson() }
            worker?.setTeaching(onTeachingFrame)
        }
    }
    var onMotion: ((Float, Float) -> Void)?
    private let control = DispatchQueue(label: "local.xingya.camera-control", qos: .userInitiated)
    private var worker: VisionCaptureWorker?
    private var generation = UUID()
    private var suspensions = Set<String>()
    private var observers: [NSObjectProtocol] = []

    init() {
        precondition(Thread.isMainThread)
        let workspace = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, String, Bool)] = [
            (NSWorkspace.willSleepNotification, "系统睡眠", true), (NSWorkspace.didWakeNotification, "系统睡眠", false),
            (NSWorkspace.screensDidSleepNotification, "屏幕睡眠", true), (NSWorkspace.screensDidWakeNotification, "屏幕睡眠", false),
            (NSWorkspace.sessionDidResignActiveNotification, "用户会话暂停", true), (NSWorkspace.sessionDidBecomeActiveNotification, "用户会话暂停", false)
        ]
        for (name, reason, entering) in events {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.sleep(reason, entering: entering)
            })
        }
    }

    func start() {
        precondition(Thread.isMainThread)
        guard !enabled else { return }
        enabled = true
        if let reason = suspensions.sorted().first { update(.interrupted(reason)); return }
        authorize()
    }

    func stop() {
        precondition(Thread.isMainThread)
        enabled = false
        preparation.cancelLesson()
        cancelWorker()
        update(.off)
    }

    deinit {
        preparation.cancelPreparation()
        worker?.requestStop()
        let workspace = NSWorkspace.shared.notificationCenter
        for observer in observers { workspace.removeObserver(observer) }
    }

    private func sleep(_ reason: String, entering: Bool) {
        if entering {
            suspensions.insert(reason)
            preparation.cancelPreparation()
            if enabled { cancelWorker(); update(.interrupted(reason)) }
        } else {
            guard suspensions.remove(reason) != nil, enabled, suspensions.isEmpty else { return }
            authorize()
        }
    }

    private func authorize() {
        cancelWorker()
        let token = generation
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: connect(token)
        case .notDetermined:
            update(.requestingPermission)
            guard generation == token, enabled else { return }
            AVCaptureDevice.requestAccess(for: .video) { [weak self] permitted in
                DispatchQueue.main.async {
                    guard let self = self, self.enabled, self.generation == token else { return }
                    if permitted { self.connect(token) }
                    else { self.enabled = false; self.update(.denied) }
                }
            }
        case .restricted, .denied: enabled = false; update(.denied)
        @unknown default: enabled = false; update(.unavailable("系统权限状态未知"))
        }
    }

    private func connect(_ token: UUID) {
        guard generation == token, enabled, suspensions.isEmpty else { return }
        update(.starting)
        guard generation == token, enabled, suspensions.isEmpty else { return }
        let camera = VisionCaptureWorker(control: control, sceneEnabled: sceneEnabled, preparation:preparation, objectFrame:onObjectFrame, status: { [weak self] state in
            guard let self = self, self.generation == token, self.enabled else { return }
            if case .unavailable = state { self.enabled = false; self.cancelWorker() }
            self.update(state)
        }, sample: { [weak self] sample in
            guard let self = self, self.generation == token, self.active,
                  ProcessInfo.processInfo.systemUptime - sample.timestamp < 0.8 else { return }
            var visible = sample
            if !self.sceneEnabled { visible.sceneLabels = []; visible.sceneTimestamp = nil }
            self.onSample?(visible)
        }, motion: { [weak self] direction, energy in
            guard let self = self, self.generation == token, self.active else { return }
            self.onMotion?(direction, energy)
        })
        worker = camera
        camera.setFingertip(followFingertip)
        camera.setSequence(sequenceEnabled || gameSequenceEnabled)
        camera.setTeaching(onTeachingFrame)
        control.async { camera.start() }
    }

    private func cancelWorker() {
        let wasActive = active
        generation = UUID()
        worker?.requestStop()
        worker = nil
        active = false
        if wasActive { onMotion?(0, 0) }
    }

    private func update(_ state: Status) {
        let changed = state != status
        let wasActive = active
        status = state
        active = state == .running
        if wasActive && !active { onMotion?(0, 0) }
        if changed { onStatus?(state) }
    }
}

private final class VisionCaptureWorker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let control: DispatchQueue
    private let frames = DispatchQueue(label: "local.xingya.camera-frames", qos: .userInitiated)
    private let detailedFrames = DispatchQueue(label: "local.xingya.camera-detail", qos: .utility)
    private let status: (VisionSense.Status) -> Void
    private let deliver: (VisionSample) -> Void
    private let motion: (Float, Float) -> Void
    private let scenes: VisionSceneWorker
    private let preparation: TeachingWarmup
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private var observers: [NSObjectProtocol] = []
    private var requestedRunning = false
    private var analyzer: VisionFrameAnalyzer?
    private var motionAnalyzer = VisionMotionAnalyzer()
    private var errors = 0
    private let stateLock = NSLock()
    private var cancelled = false
    private var latest: VisionSample?
    private var deliveryScheduled = false
    private var detailBusy = false
    private var sequenceStudy=false
    func setSequence(_ enabled:Bool){
        stateLock.lock();sequenceStudy=enabled;stateLock.unlock()
    }
    private var fingertip=false
    func setFingertip(_ enabled:Bool){
        stateLock.lock()
        fingertip=enabled;nextDetail=0
        stateLock.unlock()
    }
    private let teacher = ImitationVisionAdapter()
    private var teaching: ((ImitationObservationFrame) -> Void)?
    private var lessonID = 0
    func setTeaching(_ sink: ((ImitationObservationFrame) -> Void)?) {
        stateLock.lock()
        lessonID += 1
        teaching = sink
        nextDetail = 0
        stateLock.unlock()
        detailedFrames.async { [weak self] in
            self?.teacher.end()
            if sink != nil { self?.teacher.begin() }
        }
    }
    private func learn(_ pixel:CVPixelBuffer,at timestamp:TimeInterval,id:Int) {
        autoreleasepool {
            let observed:ImitationObservationFrame
            do {
                guard let frame=try teacher.observe(pixel,at:timestamp) else{return}
                observed=frame
            } catch {
                observed=ImitationObservationFrame(timestamp:timestamp,aspectRatio:1,personCount:0,points:[:])
            }
            DispatchQueue.main.async { [weak self] in
                guard let self=self else{return}
                self.stateLock.lock()
                let target=(!self.cancelled && self.lessonID==id) ? self.teaching:nil
                self.stateLock.unlock()
                if ProcessInfo.processInfo.systemUptime - timestamp < 0.50 {target?(observed)}
            }
        }
    }
    private var nextDetail = 0.0
    private var latestMotion: (Float, Float, TimeInterval)?
    private var motionScheduled = false

    private let objectFrame:((CVPixelBuffer,TimeInterval,Bool)->Bool)?
    init(control: DispatchQueue, sceneEnabled: Bool, preparation: TeachingWarmup, objectFrame:((CVPixelBuffer,TimeInterval,Bool)->Bool)?=nil, status: @escaping (VisionSense.Status) -> Void, sample: @escaping (VisionSample) -> Void, motion: @escaping (Float, Float) -> Void) {
        self.objectFrame=objectFrame
        self.control = control; self.status = status; self.deliver = sample
        self.motion = motion
        self.preparation = preparation
        self.scenes = VisionSceneWorker(enabled: sceneEnabled,preparation:preparation)
    }

    private var isCancelled: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return cancelled
    }

    func requestStop() {
        stateLock.lock(); cancelled = true; latest = nil; latestMotion = nil; stateLock.unlock()
        scenes.setEnabled(false)
        control.async { self.stopCapture() }
    }

    func setSceneEnabled(_ value: Bool) { scenes.setEnabled(value) }

    func start() {
        guard !isCancelled else { return }
        guard let device = AVCaptureDevice.default(for: .video) else { emit(.unavailable("未找到摄像头")); return }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            session.beginConfiguration()
            if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
            else if session.canSetSessionPreset(.low) { session.sessionPreset = .low }
            guard session.canAddInput(input), session.canAddOutput(output) else {
                session.commitConfiguration(); emit(.unavailable("无法配置视频通道")); return
            }
            session.addInput(input)
            output.alwaysDiscardsLateVideoFrames = true
            let supported = output.availableVideoPixelFormatTypes
            if let pixelFormat = [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_32BGRA].first(where: { supported.contains($0) }) {
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat]
            }
            output.setSampleBufferDelegate(self, queue: frames)
            session.addOutput(output)
            session.commitConfiguration()
            guard !isCancelled else { stopCapture(); return }
            if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
                connection.isVideoMirrored = false
            }
            watch(device)
            requestedRunning = true
            session.startRunning()
            guard !isCancelled else { stopCapture(); return }
            if session.isRunning { emit(.running) }
            else { emit(.unavailable("视频采集启动失败")) }
        } catch { emit(.unavailable("无法连接视频输入")) }
    }

    private func watch(_ device: AVCaptureDevice) {
        let center = NotificationCenter.default
        func observe(_ name: Notification.Name, object: AnyObject, action: @escaping (VisionCaptureWorker) -> Void) {
            observers.append(center.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                guard let self = self else { return }
                self.control.async { if !self.isCancelled { action(self) } }
            })
        }
        observe(.AVCaptureDeviceWasDisconnected, object: device) { $0.emit(.unavailable("设备已断开")) }
        observe(.AVCaptureSessionRuntimeError, object: session) { $0.emit(.unavailable("视频采集发生错误")) }
        observe(.AVCaptureSessionWasInterrupted, object: session) { $0.emit(.interrupted("视频设备暂时被占用")) }
        observe(.AVCaptureSessionInterruptionEnded, object: session) { worker in
            if worker.session.isRunning { worker.emit(.running) }
        }
        observe(.AVCaptureSessionDidStartRunning, object: session) { $0.emit(.running) }
        observe(.AVCaptureSessionDidStopRunning, object: session) { $0.emit(.interrupted("视频采集已暂停")) }
    }

    private func stopCapture() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        output.setSampleBufferDelegate(nil, queue: nil)
        if requestedRunning {
            session.stopRunning()
            requestedRunning = false
        }
    }

    private func emit(_ state: VisionSense.Status) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isCancelled else { return }
            self.status(state)
        }
    }

    private func publish(_ sample: VisionSample) {
        stateLock.lock()
        guard !cancelled else { stateLock.unlock(); return }
        latest = sample
        let schedule = !deliveryScheduled
        deliveryScheduled = true
        stateLock.unlock()
        if schedule {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.stateLock.lock()
                let sample = self.cancelled ? nil : self.latest
                self.latest = nil; self.deliveryScheduled = false
                self.stateLock.unlock()
                if let sample = sample { self.deliver(sample) }
            }
        }
    }

    private func publishMotion(_ direction: Float, _ energy: Float, at timestamp: TimeInterval) {
        stateLock.lock()
        guard !cancelled else { stateLock.unlock(); return }
        latestMotion = (direction, energy, timestamp)
        let schedule = !motionScheduled
        motionScheduled = true
        stateLock.unlock()
        if schedule {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.stateLock.lock()
                let sample = self.cancelled ? nil : self.latestMotion
                self.latestMotion = nil; self.motionScheduled = false
                self.stateLock.unlock()
                if let (direction, energy, timestamp) = sample,
                   ProcessInfo.processInfo.systemUptime - timestamp < 0.18 { self.motion(direction, energy) }
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !isCancelled, let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let timestamp = ProcessInfo.processInfo.systemUptime
        if let (direction, energy) = motionAnalyzer.analyze(pixel, at: timestamp) {
            publishMotion(direction, energy, at: timestamp)
        }
        if let objectFrame {
            stateLock.lock()
            let busy = detailBusy || teaching != nil || fingertip || cancelled
            stateLock.unlock()
            if objectFrame(pixel,timestamp,busy) {return}
        }
        // Heavy Vision never occupies the capture callback queue. Hold at
        // most one in-flight buffer and skip detail frames while busy.
        stateLock.lock()
        guard !cancelled, !detailBusy, timestamp >= nextDetail else { stateLock.unlock(); return }
        let lesson = teaching == nil ? nil : lessonID
        // Acquire before a real pixel buffer can be captured by this closure.
        // A pending cold synthetic preparation drains existing detailed/scene
        // work and drops new detail frames. Fast luminance attention continues.
        let gate=preparation
        guard gate.acquireDetail(teaching:lesson != nil) else {stateLock.unlock();return}
        let following=fingertip,study=sequenceStudy
        detailBusy = true; nextDetail = timestamp + (lesson == nil ? (following ? 0.103:(study ? 0.25:0.20)):0.123)
        stateLock.unlock()
        detailedFrames.async { [weak self] in
            defer{gate.releaseDetail()}
            guard let self = self else { return }
            defer { self.stateLock.lock(); self.detailBusy = false; self.stateLock.unlock() }
            guard !self.isCancelled else { return }
            if let lesson=lesson {self.learn(pixel,at:timestamp,id:lesson)}
            else {self.analyzeDetail(pixel, at: timestamp,following:following,study:study)}
        }
    }

    private func analyzeDetail(_ pixel: CVPixelBuffer, at timestamp: TimeInterval,following:Bool,study:Bool) {
        autoreleasepool {
            if analyzer == nil { analyzer = VisionFrameAnalyzer() }
            analyzer?.trackingFingertip=following
            analyzer?.watchingSequence=study
            do {
                let started = ProcessInfo.processInfo.systemUptime
                if var sample = try analyzer?.analyze(pixel, at: timestamp) {
                    errors = 0
                    let scene = scenes.snapshot(at: timestamp)
                    sample.sceneLabels = scene.labels; sample.sceneTimestamp = scene.time
                    publish(sample)
                    if !isCancelled && !following { scenes.offer(pixel, at: timestamp, frameCost: ProcessInfo.processInfo.systemUptime - started) }
                }
            } catch {
                errors += 1
                if errors == 5 { emit(.unavailable("本机视觉处理失败")) }
            }
        }
    }
}
