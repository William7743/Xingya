import Foundation
import Vision
import CoreVideo
import ImageIO
import simd

/// All camera observations are transient. Only the bounded angles and relative
/// timestamps in ImitationClip conform to Codable.
enum ImitationJoint: CaseIterable, Hashable {
    case leftShoulder, rightShoulder, leftElbow, rightElbow, leftWrist, rightWrist
    case leftHip, rightHip

    var vision: VNHumanBodyPoseObservation.JointName {
        switch self {
        case .leftShoulder: return .leftShoulder
        case .rightShoulder: return .rightShoulder
        case .leftElbow: return .leftElbow
        case .rightElbow: return .rightElbow
        case .leftWrist: return .leftWrist
        case .rightWrist: return .rightWrist
        case .leftHip: return .leftHip
        case .rightHip: return .rightHip
        }
    }
}

struct ImitationPoint {
    let position: SIMD2<Float>
    let confidence: Float
}

struct ImitationObservationFrame {
    let timestamp: TimeInterval
    let aspectRatio: Float
    let personCount: Int
    let points: [ImitationJoint: ImitationPoint]
    var faceCount: Int? = nil
    var faceYaw: Float? = nil
}

/// A candidate adapter for the existing VisionSense detail queue. It never
/// creates an AVCaptureSession or requests a camera permission. Call begin()
/// only from the explicit teaching control and end() when leaving that mode.
/// All methods belong to one serial perception queue.
final class ImitationVisionAdapter {
    private var request: VNDetectHumanBodyPoseRequest?
    private var nextTime = -Double.infinity
    private(set) var enabled = false

    func begin() {
        guard !enabled else { return }
        let body = VNDetectHumanBodyPoseRequest()
        body.preferBackgroundProcessing = true
        request = body
        enabled = true
        nextTime = -Double.infinity
    }

    func end() {
        enabled = false
        request?.cancel()
        request = nil
    }

    func observe(_ pixel: CVPixelBuffer, at timestamp: TimeInterval) throws -> ImitationObservationFrame? {
        guard let request = request, enabled, timestamp.isFinite,
              timestamp >= nextTime, CVPixelBufferGetHeight(pixel) > 0 else { return nil }
        nextTime = timestamp + 0.125
        let handler = VNImageRequestHandler(cvPixelBuffer: pixel, orientation: .up, options: [:])
        try handler.perform([request])
        return Self.extract(request.results ?? [], at: timestamp,
                            aspect: Float(CVPixelBufferGetWidth(pixel))/Float(CVPixelBufferGetHeight(pixel)))
    }

    // Offline fixture entry point uses the exact same request and extraction.
    func observe(_ image: CGImage, at timestamp: TimeInterval) throws -> ImitationObservationFrame? {
        guard let request = request, enabled, timestamp.isFinite,
              timestamp >= nextTime, image.height > 0 else { return nil }
        nextTime = timestamp + 0.125
        try VNImageRequestHandler(cgImage:image,orientation:.up,options:[:]).perform([request])
        return Self.extract(request.results ?? [],at:timestamp,aspect:Float(image.width)/Float(image.height))
    }

    static func extract(_ bodies: [VNHumanBodyPoseObservation], at timestamp: TimeInterval, aspect: Float) -> ImitationObservationFrame {
        guard bodies.count == 1, let body = bodies.first else {
            return ImitationObservationFrame(timestamp: timestamp, aspectRatio: aspect, personCount: bodies.count, points: [:])
        }
        var points: [ImitationJoint: ImitationPoint] = [:]
        for joint in ImitationJoint.allCases {
            guard let p = try? body.recognizedPoint(joint.vision) else { continue }
            points[joint] = ImitationPoint(position: SIMD2(Float(p.location.x),Float(p.location.y)),confidence:p.confidence)
        }
        return ImitationObservationFrame(timestamp: timestamp, aspectRatio: aspect, personCount: 1, points: points)
    }
}

enum ImitationMapping: String, Codable, Equatable {
    case anatomical, mirror
}

enum ImitationSide { case left, right }

private func imitationClamp(_ x: Float, _ low: Float, _ high: Float) -> Float { max(low,min(high,x)) }
private func imitationWrap(_ value: Float) -> Float { atan2(sin(value),cos(value)) }
private func imitationDistance(_ a: Float, _ b: Float) -> Float { imitationWrap(b-a) }
private func imitationUnit(_ v: SIMD3<Float>, fallback: SIMD3<Float>) -> SIMD3<Float> {
    let length = simd_length(v)
    return length > 0.000001 ? v/length : fallback
}

/// Angles describe frontal-plane arm directions in avatar body coordinates.
/// Upper zero is vertically down, +pi/2 is avatar-left. Elbow bend is signed
/// relative to the upper arm. No wrist roll or camera-depth value is learned.
struct ImitationArmAngles: Codable, Equatable {
    static let maxUpper: Float = 3.05
    static let maxElbow: Float = 2.48
    let upper: Float
    let elbow: Float

    var valid: Bool {
        upper.isFinite && elbow.isFinite && abs(upper) <= Self.maxUpper && abs(elbow) <= Self.maxElbow
    }

    static func limited(upper: Float, elbow: Float) -> ImitationArmAngles {
        ImitationArmAngles(upper: imitationClamp(imitationWrap(upper),-maxUpper,maxUpper),
                           elbow: imitationClamp(elbow,-maxElbow,maxElbow))
    }

    var reflected: ImitationArmAngles { Self.limited(upper:-upper,elbow:-elbow) }

    func interpolated(to other: ImitationArmAngles, fraction: Float) -> ImitationArmAngles {
        let u = imitationClamp(fraction,0,1)
        return Self.limited(upper:upper + imitationDistance(upper,other.upper)*u,
                            elbow:elbow+(other.elbow-elbow)*u)
    }

    /// Retarget to the avatar's actual bind lengths. Depth is a conservative
    /// forward-plane hypothesis, raised for cross-body gestures. These targets
    /// are suitable for Avatar.solveHand with its actual torso-space shoulder.
    func target(side: ImitationSide, shoulder: SIMD3<Float>, upperLength: Float, forearmLength: Float,
                upperForward: Float = 0, forearmForward: Float = 0) -> ImitationIKTarget? {
        guard valid, upperLength.isFinite, forearmLength.isFinite,
              (0.12...0.45).contains(upperLength), (0.10...0.45).contains(forearmLength),
              shoulder.x.isFinite, shoulder.y.isFinite, shoulder.z.isFinite,
              upperForward.isFinite, forearmForward.isFinite else { return nil }
        let sign: Float = side == .left ? 1 : -1
        let upperFlat = SIMD3<Float>(sin(upper),-cos(upper),0)
        let foreFlat = SIMD3<Float>(sin(upper+elbow),-cos(upper+elbow),0)
        let flatElbow = shoulder+upperFlat*upperLength
        let flatWrist = flatElbow+foreFlat*forearmLength
        func crossWeight(_ point:SIMD3<Float>,_ height:Float)->Float{
            func smooth(_ x:Float)->Float {let u=imitationClamp(x,0,1);return u*u*(3-2*u)}
            let inward=smooth((0.23-sign*point.x)/0.15)
            let below=smooth((shoulder.y+height+0.10-point.y)/0.20)
            return inward*below
        }
        // Frontal directions remain identical in projection. Additional
        // positive depth is selected by the avatar's collision preflight and
        // bounded here so an ambiguous 2D pose cannot demand arbitrary reach.
        let upperDepth=max(0.13+0.67*crossWeight(flatElbow,0.13),imitationClamp(upperForward,0,1.55))
        let forearmDepth=max(0.16+0.66*crossWeight(flatWrist,0.17),imitationClamp(forearmForward,0,1.55))
        let u = imitationUnit(upperFlat+SIMD3(0,0,upperDepth),fallback:SIMD3(sign,-1,0))
        var lower = imitationUnit(foreFlat+SIMD3(0,0,forearmDepth),fallback:u)
        let dot = imitationClamp(simd_dot(u,lower),-1,1)
        let angle = acos(dot)
        let maximum = Self.maxElbow
        // Match solveHand's near-full-extension epsilon so IK does not need to
        // stretch the arm or cross the fully straight singularity.
        let longest = upperLength+forearmLength-0.002
        let minimum = acos(imitationClamp((longest*longest-upperLength*upperLength-forearmLength*forearmLength)/(2*upperLength*forearmLength),-1,1))
        let boundedAngle = imitationClamp(angle,minimum,maximum)
        if abs(boundedAngle-angle)>0.0001 {
            var orthogonal = lower-u*dot
            if simd_length_squared(orthogonal)<0.00001 {
                let forward = SIMD3<Float>(0,0,1)
                orthogonal = forward-u*simd_dot(forward,u)
            }
            let tangent = imitationUnit(orthogonal,fallback:SIMD3(sign,0,0))
            lower = u*cos(boundedAngle)+tangent*sin(boundedAngle)
        }
        let elbowPoint = shoulder+u*upperLength
        let wrist = elbowPoint+lower*forearmLength
        // A 2D camera cannot justify a hand target buried in the torso. When
        // retargeting cannot place a central, low endpoint in front, abstain.
        if abs(elbowPoint.x)<0.10 && elbowPoint.y<shoulder.y && elbowPoint.z<0.10 { return nil }
        if abs(wrist.x)<0.12 && wrist.y<shoulder.y && wrist.z<0.13 { return nil }
        let ray = imitationUnit(wrist-shoulder,fallback:u)
        let pole = imitationUnit((elbowPoint-shoulder)-ray*simd_dot(elbowPoint-shoulder,ray),fallback:SIMD3(sign,0,0))
        return ImitationIKTarget(elbow:elbowPoint,wrist:wrist,pole:pole,flexion:boundedAngle)
    }
}

struct ImitationIKTarget {
    let elbow: SIMD3<Float>
    let wrist: SIMD3<Float>
    let pole: SIMD3<Float>
    let flexion: Float
}

struct ImitationPose: Codable, Equatable {
    let left: ImitationArmAngles
    let right: ImitationArmAngles
    var valid: Bool { left.valid && right.valid }
    var mirrored: ImitationPose { ImitationPose(left:right.reflected,right:left.reflected) }
    func mapped(_ mode: ImitationMapping) -> ImitationPose { mode == .mirror ? mirrored : self }
}

struct ImitationKeyframe: Codable, Equatable {
    let time: TimeInterval
    let pose: ImitationPose
}

struct ImitationClip: Codable, Equatable {
    static let maxDuration: TimeInterval = 6
    static let maxFrames = 60
    let schema: Int
    let mapping: ImitationMapping
    let keyframes: [ImitationKeyframe]
    var duration: TimeInterval { keyframes.last?.time ?? 0 }

    init(mapping: ImitationMapping, keyframes: [ImitationKeyframe]) {
        schema = 1; self.mapping = mapping; self.keyframes = keyframes
    }

    var valid: Bool {
        guard schema == 1, (6...Self.maxFrames).contains(keyframes.count),
              duration.isFinite, (0.65...Self.maxDuration).contains(duration), keyframes.first?.time == 0 else { return false }
        for (index, frame) in keyframes.enumerated() {
            guard frame.time.isFinite, frame.pose.valid else { return false }
            if index > 0 {
                let prior = keyframes[index-1]
                let dt = frame.time-prior.time
                guard (0.07...0.50).contains(dt), Self.velocityOK(prior.pose,frame.pose,dt:dt) else { return false }
            }
        }
        return true
    }

    private static func velocityOK(_ a: ImitationPose, _ b: ImitationPose, dt: TimeInterval) -> Bool {
        let bound = Float(dt)*7.2+0.02
        return [(a.left,b.left),(a.right,b.right)].allSatisfy {
            abs(imitationDistance($0.0.upper,$0.1.upper)) <= bound && abs($0.1.elbow-$0.0.elbow) <= bound
        }
    }

    /// Only valid, bounded clips are playable. Time is preserved, and a pose
    /// ceases to exist after the demonstrated interval; callers fade to idle.
    func sample(at time: TimeInterval) -> ImitationPose? {
        guard valid, time.isFinite, time >= 0, time <= duration else { return nil }
        if time <= 0 { return keyframes.first?.pose }
        guard let next = keyframes.firstIndex(where:{$0.time>=time}) else { return nil }
        if next == 0 { return keyframes[0].pose }
        let a=keyframes[next-1],b=keyframes[next]
        let fraction=Float((time-a.time)/(b.time-a.time))
        return ImitationPose(left:a.pose.left.interpolated(to:b.pose.left,fraction:fraction),
                             right:a.pose.right.interpolated(to:b.pose.right,fraction:fraction))
    }

    var mirrored: ImitationClip {
        ImitationClip(mapping:mapping == .mirror ? .anatomical : .mirror,
                      keyframes:keyframes.map{ImitationKeyframe(time:$0.time,pose:$0.pose.mirrored)})
    }

    func encode() -> Data? {
        guard valid else { return nil }
        return try? JSONEncoder().encode(self)
    }

    static func decode(_ data: Data) -> ImitationClip? {
        guard data.count < 64_000, let clip=try? JSONDecoder().decode(Self.self,from:data), clip.valid else { return nil }
        return clip
    }
}

/// A recording is deliberately stricter than an ordinary pose estimator. Loss
/// of a key point, more than one body, excessive gap or a geometrically abrupt
/// person change discards the unfinished clip. It does not interpolate a gap.
final class UpperBodyImitationSession {
    enum State: Equatable {
        case idle, waiting, recording, completed, interrupted(String)
    }

    private struct Candidate {
        let pose: ImitationPose
        let center: SIMD2<Float>
        let span: Float
    }

    private(set) var state: State = .idle
    private(set) var mapping: ImitationMapping = .anatomical
    private(set) var clip: ImitationClip?
    private(set) var issue: String?
    private var last: Candidate?
    private var lastTime: TimeInterval?
    private var baseTime: TimeInterval?
    private var stableFrames = 0
    private var pending: [ImitationKeyframe] = []
    private var startedAt = 0.0

    func start(mapping: ImitationMapping, at timestamp: TimeInterval) {
        guard timestamp.isFinite else { return }
        self.mapping=mapping; startedAt=timestamp
        clip=nil; issue=nil; pending.removeAll(); clearTracking(); state = .waiting
    }

    func cancel() {
        clip=nil; issue=nil; pending.removeAll(); clearTracking(); state = .idle
    }

    /// In waiting mode, three consecutive good frames precede recording.
    /// The returned pose may be previewed only while the teaching UI is on.
    @discardableResult func ingest(_ frame: ImitationObservationFrame) -> ImitationPose? {
        guard state == .waiting || state == .recording else { return nil }
        guard frame.timestamp.isFinite, frame.timestamp>=startedAt else { return invalid("时间无效") }
        if frame.personCount != 1 { return invalid(frame.personCount == 0 ? "人体暂时丢失" : "画面有多人") }
        if let count=frame.faceCount, count>1 { return invalid("画面有多张脸") }
        if let yaw=frame.faceYaw, !yaw.isFinite || abs(yaw)>0.7 { return invalid("请面向摄像头") }
        guard let candidate=Self.normalize(frame) else { return invalid("肩、肘或腕无法可靠观测") }
        if let time=lastTime {
            let dt=frame.timestamp-time
            if dt<0 { return invalid("帧顺序无效") }
            if dt<0.09 { return nil }
            guard dt<=0.50, let last=last else { return invalid("视觉帧间隔过长") }
            let drift=simd_length(candidate.center-last.center)/max(candidate.span,last.span)
            let scaleChange=abs(log(candidate.span/last.span))
            guard drift<0.60, scaleChange<0.35 else { return invalid("人体位置或尺度突变") }
        }

        let smoothed: Candidate
        if let last=last, let time=lastTime {
            let dt=Float(frame.timestamp-time)
            guard let pose=Self.smooth(last.pose,candidate.pose,dt:dt) else { return invalid("关节估计跳变") }
            smoothed=Candidate(pose:pose,center:candidate.center,span:candidate.span)
        } else { smoothed=candidate }
        last=smoothed; lastTime=frame.timestamp
        issue=nil
        let mapped=smoothed.pose.mapped(mapping)
        if state == .waiting {
            stableFrames+=1
            guard stableFrames>=3 else { return nil }
            baseTime=frame.timestamp; state = .recording
        }
        guard let base=baseTime else { return nil }
        let time=frame.timestamp-base
        if time>ImitationClip.maxDuration || pending.count>=ImitationClip.maxFrames {
            _=finish(); return nil
        }
        pending.append(ImitationKeyframe(time:time,pose:mapped))
        return mapped
    }

    /// Call from the existing UI tick when no observation has arrived. There
    /// is no implicit hold-last-pose when the camera stops providing frames.
    func expire(at timestamp: TimeInterval) {
        guard state == .waiting || state == .recording, let lastTime=lastTime else { return }
        if timestamp-lastTime>0.50 { _=invalid("视觉帧中断") }
    }

    @discardableResult func finish() -> ImitationClip? {
        if state == .completed { return clip }
        guard state == .recording else { return nil }
        let result=ImitationClip(mapping:mapping,keyframes:pending)
        pending.removeAll(); clearTracking()
        guard result.valid else { issue="有效动作片段过短或不连续";state = .interrupted(issue!);clip=nil;return nil }
        clip=result; state = .completed
        return result
    }

    private func invalid(_ reason: String) -> ImitationPose? {
        issue=reason
        clearTracking()
        if state == .recording { state = .interrupted(reason);pending.removeAll();clip=nil }
        return nil
    }

    private func clearTracking() { last=nil;lastTime=nil;baseTime=nil;stableFrames=0 }

    private static func normalize(_ frame: ImitationObservationFrame) -> Candidate? {
        guard frame.aspectRatio.isFinite, (0.5...3).contains(frame.aspectRatio) else { return nil }
        func point(_ joint: ImitationJoint) -> SIMD2<Float>? {
            guard let item=frame.points[joint], item.confidence.isFinite, item.confidence>=0.58,
                  item.position.x.isFinite,item.position.y.isFinite,
                  (0...1).contains(item.position.x),(0...1).contains(item.position.y) else{return nil}
            return SIMD2(item.position.x*frame.aspectRatio,item.position.y)
        }
        guard let ls=point(.leftShoulder), let rs=point(.rightShoulder),
              let le=point(.leftElbow), let re=point(.rightElbow),
              let lw=point(.leftWrist), let rw=point(.rightWrist) else { return nil }
        let shoulderAxis=ls-rs, span=simd_length(shoulderAxis)
        guard (0.07...1.6).contains(span) else { return nil }
        let axis=shoulderAxis/span
        // In unmirrored frontal views anatomical left is image-right.
        guard axis.x>0.72 else { return nil }
        let up=SIMD2<Float>(-axis.y,axis.x)
        let center=(ls+rs)*0.5
        if let lh=point(.leftHip), let rh=point(.rightHip) {
            let torso=center-(lh+rh)*0.5
            let length=simd_length(torso)
            guard length>span*0.5,length<span*2.9,simd_dot(torso/length,up)>0.65 else { return nil }
        }
        func arm(_ s:SIMD2<Float>,_ e:SIMD2<Float>,_ w:SIMD2<Float>)->ImitationArmAngles? {
            let a=(e-s)/span,b=(w-e)/span
            let aLength=simd_length(a),bLength=simd_length(b)
            // Reject severe foreshortening and implausible limb geometry;
            // a 2D camera does not resolve depth-pointing arm poses.
            guard (0.25...1.45).contains(aLength),(0.22...1.35).contains(bLength),
                  (0.48...2.15).contains(aLength/bLength) else { return nil }
            let ua=atan2(simd_dot(a,axis),-simd_dot(a,up))
            let ub=atan2(simd_dot(b,axis),-simd_dot(b,up))
            let bend=imitationDistance(ua,ub)
            guard abs(bend)<2.85 else { return nil }
            return ImitationArmAngles.limited(upper:ua,elbow:bend)
        }
        guard let left=arm(ls,le,lw),let right=arm(rs,re,rw) else{return nil}
        return Candidate(pose:ImitationPose(left:left,right:right),center:center,span:span)
    }

    private static func smooth(_ from: ImitationPose,_ to: ImitationPose,dt: Float)->ImitationPose? {
        let alpha=1-exp(-dt/0.10)
        let maxStep=6.5*dt
        func arm(_ a:ImitationArmAngles,_ b:ImitationArmAngles)->ImitationArmAngles? {
            let upper=imitationDistance(a.upper,b.upper),elbow=b.elbow-a.elbow
            // One-frame keypoint snaps cannot become a new action.
            guard abs(upper)<=12*dt+0.25,abs(elbow)<=13*dt+0.25 else{return nil}
            return ImitationArmAngles.limited(upper:a.upper+imitationClamp(upper*alpha,-maxStep,maxStep),
                                               elbow:a.elbow+imitationClamp(elbow*alpha,-maxStep,maxStep))
        }
        guard let left=arm(from.left,to.left),let right=arm(from.right,to.right) else{return nil}
        return ImitationPose(left:left,right:right)
    }
}
