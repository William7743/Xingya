import Foundation
import simd

/// A deterministic animation controller inspired by human gaze/blink research.
/// Not a physiological or neural simulator. It does not inspect the desktop.
/// Feed the unmodified intent frame each time; do not feed output dx/dy back into
/// the caller's intent filter. Frame requires eyeX, eyeY and blink Float fields.
final class Oculomotor {
    private typealias Pair = SIMD2<Float>
    private let tick: Double = 1.0 / 240.0
    private var time: Double = 0, remainder: Double = 0
    private var initialized = false
    private var previousFrameTime: Float = 0
    private var head = Pair.zero, velocity = Pair.zero, gaze = Pair.zero
    private var delay = [Pair](repeating: .zero, count: 11)
    private var delayCursor = 0
    private var micro = Pair.zero, microFrom = Pair.zero, microTarget = Pair.zero
    private var microStart: Double = 0, microEnd: Double = 0
    private var nextMicro: Double = 0.72
    private var microNumber = 0, blinkNumber = 0
    private var blinkPressure: Double = 0, blinkThreshold: Double = 3.1
    private var blinkStart: Double = -.infinity, blinkFast = false
    private var blinkInitial: Float = 0
    private var pendingStartle: Double = .infinity, lastStartle: Double = -.infinity
    private var startleArmed = true, speechArmed = false
    private var lastBlink: Double = -.infinity
    private var suppressed = false

    /// The live host may keep involuntary lid motion running during arm
    /// and leg control. Head and gaze remain under the movement's authority.
    var coordinatedLids=false
    /// Defer a new spontaneous blink for the short strike of the sword.
    /// Never truncate a blink already in progress.
    var holdBlink=false
    init() {}

    func step(_ f: Frame, manual: Bool, still: Bool) -> Frame {
        var out = f
        let raw = Pair(Self.clamp(f.dx,-1,1),Self.clamp(f.dy,-1,1))
        let sleep = Self.clamp(f.sleep,0,1)
        let explicitEyes = max(Self.clamp(f["eyes"],0,1),Self.clamp(f["lwink"],0,1),Self.clamp(f["rwink"],0,1)) > 0.0001
        let commandedHead = manual || abs(Self.clamp(f["yaw"],-1,1)) + abs(Self.clamp(f["nod"],-1,1)) > 0.02
        let dt = f.dt.isFinite && f.dt > 0 ? Double(f.dt) : 0
        let rewound = f.t.isFinite && f.t < previousFrameTime-0.05
        if !initialized || rewound {
            reset(raw)
            initialized = true
        }
        if f.t.isFinite { previousFrameTime = f.t }

        // Debug stillness is exact. Voluntary eye commands are never contaminated
        // by an automatic binocular blink (important for left/right wink commands).
        // Sleeping lids remain controlled by f.sleep in Avatar.expression.
        let inhibit = still || (manual && !coordinatedLids) || explicitEyes || sleep > 0.15
        if inhibit || dt > 0.25 {
            time += min(dt,0.25)
            settle(raw)
            blinkStart = -.infinity;pendingStartle = .infinity;blinkPressure = 0
            nextMicro = time+0.72;micro = .zero;microFrom = .zero;microTarget = .zero
            microStart = time;microEnd = time
            speechArmed = false
            startleArmed = Self.clamp(f.alert,0,1) < 0.25
            suppressed = true
            out.dx = raw.x;out.dy = raw.y
            let eye = (still || sleep > 0.15) ? Pair.zero : raw*0.28
            out.eyeX = eye.x;out.eyeY = eye.y;out.blink = 0
            return out
        }
        if suppressed {
            suppressed = false
            nextMicro = time+0.72
            blinkThreshold = interval()
        }
        let work = Self.clamp(f.work,0,1), talk = Self.clamp(f.talk,0,1)
        let alert = Self.clamp(f.alert,0,1)
        // Latch even a one-frame event before fixed-step integration. A pending
        // reflex survives the input dropping back to zero before its onset.
        if dt > 0, alert < 0.25, time-lastStartle > 1.2 { startleArmed = true }
        if dt > 0, alert > 0.60, startleArmed, time-lastStartle > 1.2 {
            pendingStartle = time+0.030
            lastStartle = time;startleArmed = false
        }
        if dt > 0, talk > 0.55 { speechArmed = true }
        if dt > 0, talk < 0.16, speechArmed {
            speechArmed = false
            // Prefer a sufficiently mature blink at a conversational pause.
            // This is an animation heuristic, not inferred speech segmentation.
            if blinkPressure > 1.25, time-lastBlink > 1.3 {
                blinkPressure = max(blinkPressure,blinkThreshold)
            }
        }

        remainder += dt
        while remainder+0.0000001 >= tick {
            remainder = max(0,remainder-tick)
            time += tick
            let h = Float(tick)
            let delayed = delay[delayCursor]
            delay[delayCursor] = raw
            delayCursor = (delayCursor+1)%delay.count
            if commandedHead {
                head = raw;velocity = .zero
            } else {
                // Exact critically damped update: stable, no overshoot, no drift.
                let omega: Float = 13
                let offset = head-delayed
                let term = (velocity+omega*offset)*h
                let decay = exp(-omega*h)
                head = delayed+(offset+term)*decay
                velocity = (velocity-omega*term)*decay
            }
            gaze += (raw-gaze)*(1-exp(-h*44))
            if time >= nextMicro {
                microNumber += 1
                microFrom = micro
                // Bounded deterministic fixation changes, never framewise noise.
                // Tiny gaze shifts affect eyes only, never the camera/head target.
                let strength: Float = commandedHead ? 0 : (1-0.58*work)*(1-0.75*alert)
                microTarget = Pair((Self.unit(microNumber,0.17)*2-1)*0.095,
                                   (Self.unit(microNumber,0.63)*2-1)*0.050)*strength
                microStart = time
                microEnd = time+0.038+Double(Self.unit(microNumber,0.39))*0.024
                nextMicro = time+0.58+Double(Self.unit(microNumber,0.81))*0.66
            }
            let u = Self.clamp(Float((time-microStart)/max(0.001,microEnd-microStart)),0,1)
            // Minimum-jerk saccade transition, held still until the next fixation.
            let s = u*u*u*(10+u*(-15+6*u))
            micro = microFrom+(microTarget-microFrom)*s
            blinkPressure += tick*Double(1+0.30*talk-0.42*work)
            if time >= pendingStartle {
                beginBlink(fast:true)
                pendingStartle = .infinity
            } else if !holdBlink, blinkPressure >= blinkThreshold, time-blinkStart > 0.30, time-lastStartle > 0.55 {
                beginBlink(fast:false)
            }
        }
        if manual {
            gaze=raw
            out.dx=raw.x;out.dy=raw.y
            out.eyeX=raw.x*0.28;out.eyeY=raw.y*0.28
            out.blink=blinkEnvelope()
            return out
        }
        let quietHead = commandedHead ? raw : head
        // As the head catches the target, residual eye-in-head eccentricity falls.
        // This is deliberately scaled for a small mesh displacement, not degrees.
        let compensation: Pair = (gaze-quietHead)*Float(0.88)
        let fixation: Pair = raw*Float(0.28)+micro
        let eye: Pair = (compensation+fixation)*(1-sleep)
        out.dx = Self.clamp(quietHead.x,-1,1);out.dy = Self.clamp(quietHead.y,-1,1)
        out.eyeX = Self.clamp(eye.x,-1,1);out.eyeY = Self.clamp(eye.y,-1,1)
        out.blink = blinkEnvelope()
        return out
    }

    private func beginBlink(fast: Bool) {
        // A reflex arriving during an ordinary blink continues from the current
        // closure; never reopen for one frame just to start a new blink envelope.
        blinkInitial = blinkEnvelope()
        blinkStart = time;lastBlink = time;blinkFast = fast
        blinkPressure = 0;blinkNumber += 1;blinkThreshold = interval()
    }

    private func blinkEnvelope() -> Float {
        let t = time-blinkStart
        let close = blinkFast ? 0.035 : 0.060
        let hold = blinkFast ? 0.030 : 0.035
        let reopen = blinkFast ? 0.115 : 0.145
        guard t >= 0, t < close+hold+reopen else { return 0 }
        if t < close { return blinkInitial+(1-blinkInitial)*Self.smooth(Float(t/close)) }
        if t < close+hold { return 1 }
        return 1-Self.smooth(Float((t-close-hold)/reopen))
    }

    private func interval() -> Double {
        2.65+Double(Self.unit(blinkNumber+1,0.29))*1.5
    }

    private func settle(_ raw: Pair) {
        head = raw;velocity = .zero;gaze = raw;remainder = 0
        for i in delay.indices { delay[i] = raw }
        delayCursor = 0
    }

    private func reset(_ raw: Pair) {
        time = 0;settle(raw)
        micro = .zero;microFrom = .zero;microTarget = .zero
        microStart = 0;microEnd = 0;nextMicro = 0.72;microNumber = 0
        blinkNumber = 0;blinkPressure = 0;blinkThreshold = 3.1
        blinkStart = -.infinity;blinkInitial = 0;pendingStartle = .infinity;lastStartle = -.infinity
        startleArmed = true;speechArmed = false;lastBlink = -.infinity;suppressed = false
    }

    private static func clamp(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
        x.isFinite ? min(hi,max(lo,x)) : 0
    }
    private static func smooth(_ x: Float) -> Float {
        let u = clamp(x,0,1)
        return u*u*(3-2*u)
    }
    private static func unit(_ index: Int, _ offset: Double) -> Float {
        // A low-discrepancy sequence: reproducible across runs and frame rates.
        Float((Double(index)*0.6180339887498949+offset).truncatingRemainder(dividingBy:1))
    }
}
