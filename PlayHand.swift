import Foundation
import SceneKit
import simd

/// An optional right-arm presentation layer. Call after the normal body/arm pose,
/// on the same render thread. The controller grants this layer exclusive ownership
/// of the right arm until `isActive` becomes false (including its release).
/// No geometry, bone positions, left-arm state, sword state or input device changes.
final class PlayHand {
    enum Sign: String, CaseIterable { case rock, paper, scissors, point }
    private unowned let avatar: Avatar
    private(set) var sign: Sign = .paper
    private(set) var weight: Float = 0
    private var requested = false
    private var envelope = PHResponse()
    private var channels = (0..<45).map { _ in PHResponse() }
    private var seeded = false
    private var clearingThumb = true
    private var heldFingers = [Float]()
    private let jointNames = ["thumb.cmc", "thumb.mcp", "thumb.ip",
        "index.mcp", "index.pip", "index.dip", "middle.mcp", "middle.pip", "middle.dip",
        "ring.mcp", "ring.pip", "ring.dip", "little.mcp", "little.pip", "little.dip"]

    var isActive: Bool { requested || weight > 0 }
    var isPresented: Bool {
        let goal = Self.settings(sign)
        return requested && !clearingThumb && weight > 0.98 && channels.indices.allSatisfy {
            abs(channels[$0].velocity) < 0.055 && abs(channels[$0].value-goal[$0]) < 0.015
        }
    }

    init(_ avatar: Avatar) { self.avatar = avatar }
    /// Repeated calls with the same sign do not restart the motion. Changing a sign
    /// keeps the current joint values and velocities, including during release.
    func show(_ sign: Sign) {
        if !requested || self.sign != sign {
            clearingThumb = true; heldFingers = channels.map { $0.value }
        }
        self.sign = sign; requested = true
    }
    /// Releases to the live underlying pose. Do not start another right-arm owner
    /// until isActive is false; the existing sword action then runs unchanged.
    func stop() { requested = false }
    /// Priority hand-off only. Clears this layer's state without writing any joint,
    /// so the host can first capture the visible pose, then blend its priority task
    /// from that pose. Call before the next normal draw / priority-owner update.
    /// A reset alone intentionally does not promise a smooth priority transition.
    func reset() {
        requested = false; weight = 0; envelope = PHResponse(); seeded = false
        clearingThumb = true; heldFingers.removeAll(keepingCapacity: true)
        for i in channels.indices { channels[i] = PHResponse() }
    }

    /// `viewerWorldPosition` is optional for perspective cameras. Orthographic
    /// presentation defaults to the scene camera's viewing direction, not its
    /// arbitrary distance. Hold that viewer fixed while taking alternate QA views.
    func update(_ frame: Frame, viewerWorldPosition: SIMD3<Float>? = nil) {
        guard isActive else { return }
        let dt = frame.dt.isFinite ? min(0.10, max(0, frame.dt)) : 0
        guard dt > 0 else { return }
        envelope.advance(to: requested ? 1 : 0, omega: requested ? 6 : 7, dt: dt)
        if !requested && envelope.value < 0.0004 && abs(envelope.velocity) < 0.004 {
            envelope = PHResponse(); weight = 0; return
        }
        weight = min(1, max(0, envelope.value))
        let settings = Self.settings(sign)
        let clear = Self.settings(.paper)
        if !seeded {
            for i in channels.indices { channels[i].value = clear[i] }
            heldFingers = clear; seeded = true
        }
        // First move the thumb out of the finger sweep, then shape the four
        // fingers, then brace the thumb. This ordering also survives interruptions.
        if clearingThumb && (0..<9).allSatisfy({ abs(channels[$0].value-clear[$0]) < 0.065 }) {
            clearingThumb = false
        }
        for i in 9..<45 {
            channels[i].advance(to: clearingThumb ? heldFingers[i] : settings[i], omega: 18, dt: dt)
        }
        let fingersReady = (9..<45).allSatisfy {
            abs(channels[$0].value-settings[$0]) < 0.07 && abs(channels[$0].velocity) < 0.9
        }
        let brace = requested && !clearingThumb && fingersReady
        var thumbGoal = brace ? settings : clear
        if brace && sign != .paper && channels[0].value < settings[0]-0.055 {
            // Travel around the fingers in front of the palm before adducting.
            // A straight interpolation across the CMC angles clips the index.
            thumbGoal = clear; thumbGoal[0] = settings[0]
        } else if !brace && (abs(channels[1].value-clear[1]) > 0.07 || abs(channels[2].value-clear[2]) > 0.13) {
            // Reverse the same corridor on release: move out, then lower.
            thumbGoal[0] = max(1.05, channels[0].value)
        }
        for i in 0..<9 { channels[i].advance(to: thumbGoal[i], omega: 24, dt: dt) }

        let torso = avatar.torso
        // Palm centre beside the right cheek, with room for the longest finger.
        // All distances are thorax-relative metres; only existing bones rotate.
        let centre = SIMD3<Float>(-0.302, 0.272, 0.238)
        let worldCentre = torso.simdConvertPosition(centre, to: nil)
        var facing: SIMD3<Float>
        if let viewer = viewerWorldPosition, simd_length_squared(viewer-worldCentre) > 0.01 {
            facing = torso.simdConvertVector(simd_normalize(viewer-worldCentre), from: nil)
        } else {
            facing = torso.simdConvertVector(avatar.camera.simdWorldOrientation.act(SIMD3(0,0,1)), from: nil)
        }
        // Gentle camera accommodation only: never flip the palm for a camera behind her.
        let yaw = min(0.48, max(-0.48, atan2(facing.x, max(0.25, facing.z))))
        let pitch = min(0.18, max(-0.18, facing.y))
        let normal = simd_normalize(SIMD3<Float>(sin(yaw), pitch, cos(yaw)))
        let finger = simd_normalize(SIMD3<Float>(-0.10, 1, 0))
        let x = simd_normalize(simd_cross(-finger, normal))
        let y = simd_normalize(simd_cross(normal, x))
        let rotation = simd_quatf(simd_float3x3(columns: (x,y,normal)))
        let armNodes = ["R.shoulder","R.elbow","R.radius","R.wrist"].map { avatar[$0] }
        let baselineArm = armNodes.map { $0.simdOrientation }
        _ = avatar.solveHand(0, centre, rotation, SIMD3(0,-0.055,0.008),
                             SIMD3(-0.87,-0.50,0.65), 1)
        // Blend joint rotations, not a moving IK endpoint. This avoids the elbow
        // plane accelerating through a near-straight-arm singularity on release.
        for (node, baseline) in zip(armNodes, baselineArm) {
            node.simdOrientation = simd_slerp(baseline, node.simdOrientation, weight)
        }

        let hand = avatar.hands[0]
        for (i, name) in jointNames.enumerated() {
            let fullName = "R." + name
            guard let node = hand.joints[fullName] else { continue }
            let baseline = node.simdOrientation
            _ = hand.setJoint(fullName, flexion: channels[3*i].value,
                              abduction: channels[3*i+1].value, opposition: channels[3*i+2].value)
            if i == 0 {
                // HumanHand.pose() has a wider coordinated CMC adduction range
                // than its optional setJoint() abduction clamp. Use that existing
                // native range so the thumb closes across, not beside, the fist.
                let qz = simd_quatf(angle: -(0.86+channels[1].value), axis: SIMD3(0,0,1))
                let qx = simd_quatf(angle: -channels[0].value, axis: SIMD3(1,0,0))
                let qy = simd_quatf(angle: -channels[2].value, axis: SIMD3(0,1,0))
                node.simdOrientation = qz*qx*qy
            }
            node.simdOrientation = simd_slerp(baseline, node.simdOrientation, weight)
        }
    }

    // Explicit, bounded anatomical angles: flexion / abduction / opposition.
    // Four non-thumb digits retain individual lengths and slightly different curl.
    private static func settings(_ sign: Sign) -> [Float] {
        let open = sign == .paper
        var values = [Float]()
        func joint(_ flex: Float, _ abduct: Float = 0, _ oppose: Float = 0) {
            values += [flex, abduct, oppose]
        }
        if open {
            joint(0.08, 0.08, -0.10); joint(0.10); joint(0.05)
        } else if sign == .rock {
            joint(1.15, -0.36, -1.20); joint(0.80); joint(0.35)
        } else {
            joint(1.05, -0.65, -1.25); joint(1.0); joint(0.35)
        }
        for digit in 0..<4 {
            let extended = open || digit == 0 && (sign == .scissors || sign == .point)
                || digit == 1 && sign == .scissors
            if extended {
                let spread: [Float] = open ? [0.16,0.025,-0.09,-0.22]
                    : sign == .scissors ? [0.26,-0.11,0,0] : [0.02,0,0,0]
                joint(0.035 + Float(digit)*0.008, spread[digit]); joint(0.025); joint(0.035)
            } else {
                let mcp: [Float] = [1.00,1.02,1.04,1.06]
                let pip: [Float] = [1.75,1.77,1.78,1.78]
                let dip: [Float] = [1.30,1.30,1.30,1.25]
                joint(mcp[digit], [-0.025,-0.008,0.015,0.04][digit]); joint(pip[digit]); joint(dip[digit])
            }
        }
        return values
    }
}

/// Exact critically damped step. Target changes retain velocity; no timer restart
/// or frame-rate-dependent lerp is involved in a mid-gesture interruption.
private struct PHResponse {
    var value: Float = 0, velocity: Float = 0
    mutating func advance(to target: Float, omega: Float, dt: Float) {
        let displacement = value-target
        let c = velocity+omega*displacement
        let decay = exp(-omega*dt)
        value = target+(displacement+c*dt)*decay
        velocity = (velocity-omega*c*dt)*decay
    }
}
