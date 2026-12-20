import Foundation
import CoreGraphics
import CoreText
import simd

/// A drawing in viewer-oriented coordinates: +x right, +y up.
/// A unit radius corresponds to 0.17 metres when used on a 0.34 m work plane.
struct AirPen {
    enum Shape: String, CaseIterable { case star, heart, circle, infinity, spiral }

    /// The actual sampled contour geometry, after aspect-preserving normalization
    /// and corner rounding. Each array is one uninterrupted ink stroke.
    let strokes: [[SIMD2<Float>]]
    let duration: Double
    /// 1 for a full work-plane drawing. A complex glyph may be reduced
    /// uniformly so its contour can be followed without rushing the hand.
    let drawingScale: Float
    /// True only when the original 14-second centerline plan could not be made.
    let usedExtendedHanzi: Bool
    var strokeCount: Int { strokes.count }

    private let segments: [Phase]
    private let timeScale: Double
    private let nominalDuration: Double

    init?(glyph: String) {
        guard let scalar = glyph.unicodeScalars.first, glyph.unicodeScalars.count == 1 else { return nil }
        let code = scalar.value
        let latin = (0x30...0x39).contains(code) || (0x41...0x5A).contains(code) || (0x61...0x7A).contains(code)
        let han = (0x3400...0x4DBF).contains(code) || (0x4E00...0x9FFF).contains(code)
        guard latin || han, let paths = Self.glyphContours(glyph, code: UniChar(code), han: han) else { return nil }
        self.init(raw: paths, kind: han ? .hanOutline : .latin)
    }

    init?(shape: Shape) {
        self.init(raw: [Self.shapePoints(shape)], kind: .shape)
    }

    init?(strokes: [[SIMD2<Float>]]) {
        self.init(raw: strokes, kind: .custom)
    }

    /// Handwriting medians, already ordered and in x-right/y-up coordinates.
    /// Endpoints and stroke order are preserved. No contour is implicitly closed.
    init?(hanzi: [[SIMD2<Float>]]) {
        if let existing = AirPen(raw: hanzi, kind: .hanzi) {
            self = existing
        } else {
            self.init(raw: hanzi, kind: .hanziExtended)
        }
    }

    /// Upper bound on the number of ink samples for any phase offset of a
    /// uniformly sampled frame clock. Ink intervals are half open.
    func inkSampleUpperBound(atHz hz: Double) -> Int {
        guard hz.isFinite, hz > 0, hz <= 1000 else { return 0 }
        return segments.reduce(0) { count, phase in
            if case .draw = phase.kind { return count + Int(ceil(phase.duration * timeScale * hz)) }
            return count
        }
    }

    /// Negative/non-finite time returns the first point without ink, and time
    /// at or beyond the end returns the last point without ink. During a lift,
    /// the stroke index names the next contour. Keep ink off while repositioning.
    func sample(_ seconds: Double) -> (point: SIMD2<Float>, ink: Bool, stroke: Int) {
        guard seconds.isFinite, seconds >= 0 else { return (strokes[0][0], false, 0) }
        if seconds >= duration { return (strokes.last!.last!, false, strokes.count - 1) }
        let local = min(seconds / timeScale, nominalDuration)
        let phase = phase(at: local)
        let t = max(0, min(phase.duration, local - phase.start))
        switch phase.kind {
        case .draw(let stroke):
            return (stroke.sample(t), true, phase.stroke)
        case .travel(let from, let to):
            let u = min(1, max(0, Float(t / phase.duration)))
            // Quintic rest-to-rest transfer; zero endpoint velocity and acceleration.
            let q = u * u * u * (10 + u * (-15 + 6 * u))
            return (from + (to - from) * q, false, phase.stroke)
        }
    }

    /// Optional positive depth-clearance signal in the same normalized
    /// units as x/y. Zero while drawing and outside the plan; smoothly
    /// rises and falls during each ink-off interval. The host determines
    /// which physical depth direction moves the finger away from the plane.
    func lift(_ seconds: Double) -> Float {
        guard seconds.isFinite, seconds >= 0, seconds < duration else { return 0 }
        let local = seconds / timeScale
        let phase = phase(at: local)
        guard case .travel = phase.kind else { return 0 }
        let u = Float(max(0, min(1, (local - phase.start) / phase.duration)))
        let span = Float(phase.duration * timeScale)
        // On the 0.34m plane this caps the intended lift at 3.4cm and
        // its ideal depth acceleration at about 2.5m/s².
        let amplitude = min(0.20, 0.74 * span * span)
        let wave = sin(Float.pi * u)
        return amplitude * wave * wave
    }

    private func phase(at local: Double) -> Phase {
        var low = 0, high = segments.count - 1
        while low < high {
            let mid = (low + high) / 2
            if local < segments[mid].end { high = mid } else { low = mid + 1 }
        }
        return segments[low]
    }

    private enum Kind { case hanOutline, hanzi, hanziExtended, latin, shape, custom }
    private struct Phase {
        enum Content {
            case draw(Track)
            case travel(SIMD2<Float>, SIMD2<Float>)
        }
        let start: Double
        let duration: Double
        let stroke: Int
        let kind: Content
        var end: Double { start + duration }
    }

    // Conservative limits in normalized coordinates. The physical conversion
    // is 0.17 m per unit, subject to the host rig's reach/acceleration limits.
    private static let drawCruise: Float = 2.7
    private static let tangentialAcceleration: Float = 8.0
    private static let curvatureAcceleration: Float = 9.0
    private static let travelCruise: Float = 2.7
    private static let travelAcceleration: Float = 12.0
    private static let sampleSpacing: Float = 0.013

    private struct Plan {
        let tracks: [Track]
        let phases: [Phase]
        let duration: Double
        let length: Float
    }

    private init?(raw input: [[SIMD2<Float>]], kind: Kind) {
        let extended = kind == .hanziExtended
        let maxStrokes = extended ? 36 : 24
        guard let normalized = Self.normalize(input, maxStrokes: maxStrokes) else { return nil }
        let rounded = normalized.map { Self.roundCorners($0, allowClosure: kind != .hanzi && !extended) }
        let rawLength = rounded.reduce(Float(0)) { sum, contour in
            sum + zip(contour, contour.dropFirst()).reduce(Float(0)) { $0 + simd_length($1.1 - $1.0) }
        }
        guard rawLength.isFinite, rawLength <= (extended ? 80 : 45) else { return nil }
        let maximum: Double
        let scales: [Float]
        switch kind {
        case .shape: maximum = 5; scales = [1]
        case .latin: maximum = 9.5; scales = [1, 0.94, 0.88, 0.82]
        case .hanOutline: maximum = 14; scales = [1, 0.94, 0.88, 0.82, 0.76, 0.70, 0.66]
        case .hanzi: maximum = 14; scales = [1, 0.94, 0.88, 0.82, 0.76, 0.70, 0.66, 0.60]
        case .hanziExtended: maximum = 35; scales = [1, 0.92, 0.80, 0.68, 0.60]
        case .custom: maximum = 14; scales = [1]
        }
        // More intricate outlines fit a slightly smaller drawing within the
        // work plane. The aspect ratio, contour order and safe speed stay fixed.
        var chosen: (Plan, Float)?
        for scale in scales {
            if let plan = Self.plan(rounded, scale: scale), plan.duration <= maximum {
                chosen = (plan, scale); break
            }
        }
        guard let (plan, drawingScale) = chosen else { return nil }
        let target: Double
        switch kind {
        case .shape: target = 4.1
        case .latin: target = min(8.5, max(3.5, 3.3 + Double(plan.length) * 0.17))
        case .hanOutline, .hanzi: target = min(13.5, max(7.0, 6.4 + Double(plan.length) * 0.26 + Double(plan.tracks.count - 1) * 0.15))
        case .hanziExtended: target = plan.duration
        case .custom: target = min(12.5, max(3.2, 2.5 + Double(plan.length) * 0.29 + Double(plan.tracks.count - 1) * 0.18))
        }
        let playbackScale = max(1, target / plan.duration)
        guard plan.duration * playbackScale <= maximum + 0.0001 else { return nil }
        strokes = plan.tracks.map(\.points)
        duration = plan.duration * playbackScale
        nominalDuration = plan.duration
        timeScale = playbackScale
        segments = plan.phases
        self.drawingScale = drawingScale
        self.usedExtendedHanzi = extended
    }

    private static func plan(_ input: [[SIMD2<Float>]], scale: Float) -> Plan? {
        var tracks: [Track] = []
        var length: Float = 0
        for contour in input {
            guard let track = Track(polyline: contour.map { $0 * scale }) else { return nil }
            length += track.length
            tracks.append(track)
        }
        var phases: [Phase] = []
        var cursor = 0.0
        for (index, track) in tracks.enumerated() {
            if index > 0 {
                let from = tracks[index - 1].points.last!, to = track.points[0]
                let distance = simd_length(to - from)
                let moveTime = Double(max(0.28, 1.875 * distance / Self.travelCruise,
                                          sqrt(5.78 * distance / Self.travelAcceleration)))
                phases.append(Phase(start: cursor, duration: moveTime, stroke: index, kind: .travel(from, to)))
                cursor += moveTime
            }
            phases.append(Phase(start: cursor, duration: track.duration, stroke: index, kind: .draw(track)))
            cursor += track.duration
        }
        guard cursor.isFinite, cursor > 0 else { return nil }
        return Plan(tracks: tracks, phases: phases, duration: cursor, length: length)
    }

    /// One contour's arc-length approximation and velocity-limited time law.
    /// A cubic interpolation supplies a continuous geometric tangent.
    private struct Track {
        let points: [SIMD2<Float>]
        let lengths: [Float]
        let tangents: [SIMD2<Float>]
        let speeds: [Float]
        let times: [Double]
        var length: Float { lengths.last! }
        var duration: Double { times.last! }

        init?(polyline: [SIMD2<Float>]) {
            guard polyline.count >= 2 else { return nil }
            var arc: [Float] = [0]
            for i in 1..<polyline.count { arc.append(arc.last! + simd_length(polyline[i] - polyline[i - 1])) }
            guard let total = arc.last, total > 0.002, total.isFinite else { return nil }
            let count = max(4, Int(ceil(total / AirPen.sampleSpacing)))
            guard count <= 4000 else { return nil }
            var dense: [SIMD2<Float>] = []
            dense.reserveCapacity(count + 1)
            var edge = 1
            for i in 0...count {
                if i == count { dense.append(polyline.last!); continue }
                let s = total * Float(i) / Float(count)
                while edge < arc.count - 1 && arc[edge] < s { edge += 1 }
                let ds = arc[edge] - arc[edge - 1]
                let ratio = ds > 0.0000001 ? max(0, min(1, (s - arc[edge - 1]) / ds)) : 0
                dense.append(polyline[edge - 1] + (polyline[edge] - polyline[edge - 1]) * ratio)
            }
            var compact: [SIMD2<Float>] = []
            for p in dense where compact.last.map({ simd_length(p - $0) > 0.000001 }) ?? true { compact.append(p) }
            guard compact.count >= 3 else { return nil }
            var distance: [Float] = [0]
            var directions: [SIMD2<Float>] = []
            for i in 1..<compact.count {
                let delta = compact[i] - compact[i - 1], ds = simd_length(delta)
                distance.append(distance.last! + ds)
                directions.append(delta / ds)
            }
            var tangent = [directions[0]]
            var limits = [Float](repeating: AirPen.drawCruise, count: compact.count)
            limits[0] = 0; limits[limits.count - 1] = 0
            for i in 1..<(compact.count - 1) {
                let a = directions[i - 1], b = directions[i]
                let sum = a + b
                let magnitude = simd_length(sum)
                let angle = acos(max(-1, min(1, simd_dot(a, b))))
                let ds = (distance[i + 1] - distance[i - 1]) * 0.5
                let curvature = angle / max(ds, 0.000001)
                if magnitude < 0.12 || angle > 2.75 {
                    tangent.append(.zero)
                    limits[i] = 0
                } else {
                    tangent.append(sum / magnitude)
                    if curvature > 0.00001 {
                        limits[i] = min(limits[i], sqrt(AirPen.curvatureAcceleration / curvature))
                    }
                }
            }
            tangent.append(directions.last!)
            // Forward and backward reachability enforce bounded tangential acceleration.
            for i in 1..<compact.count {
                let ds = distance[i] - distance[i - 1]
                limits[i] = min(limits[i], sqrt(limits[i - 1] * limits[i - 1] + 2 * AirPen.tangentialAcceleration * ds))
            }
            for i in stride(from: compact.count - 2, through: 0, by: -1) {
                let ds = distance[i + 1] - distance[i]
                limits[i] = min(limits[i], sqrt(limits[i + 1] * limits[i + 1] + 2 * AirPen.tangentialAcceleration * ds))
            }
            var clock: [Double] = [0]
            for i in 1..<compact.count {
                let sum = limits[i - 1] + limits[i], ds = distance[i] - distance[i - 1]
                // Adjacent stopped points signal an unresolved reversal or
                // degenerate shape. Refuse it rather than creating a jump.
                guard sum > 0.00001 else { return nil }
                let dt = 2 * Double(ds) / Double(sum)
                guard dt.isFinite, dt > 0 else { return nil }
                clock.append(clock.last! + dt)
            }
            points = compact; lengths = distance; tangents = tangent; speeds = limits; times = clock
        }

        func sample(_ elapsed: Double) -> SIMD2<Float> {
            if elapsed <= 0 { return points[0] }
            if elapsed >= duration { return points.last! }
            var low = 0, high = times.count - 1
            while low + 1 < high {
                let mid = (low + high) / 2
                if times[mid] <= elapsed { low = mid } else { high = mid }
            }
            let dt = Float(elapsed - times[low])
            let interval = Float(times[high] - times[low])
            let ds = lengths[high] - lengths[low]
            let acceleration = (speeds[high] - speeds[low]) / interval
            let u = max(0, min(1, (speeds[low] * dt + acceleration * dt * dt * 0.5) / ds))
            let u2 = u * u, u3 = u2 * u
            let a = 2 * u3 - 3 * u2 + 1
            let b = u3 - 2 * u2 + u
            let c = -2 * u3 + 3 * u2
            let d = u3 - u2
            let p0 = points[low], p1 = points[high]
            let t0 = tangents[low] * ds, t1 = tangents[high] * ds
            return p0 * a + t0 * b + p1 * c + t1 * d
        }
    }

    private static func normalize(_ input: [[SIMD2<Float>]], maxStrokes: Int) -> [[SIMD2<Float>]]? {
        guard !input.isEmpty, input.count <= maxStrokes,
              input.reduce(0, { $0 + min(4097, $1.count) }) <= 4096,
              input.allSatisfy({ $0.count >= 2 && $0.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) }) else { return nil }
        var lowX = Double.infinity, lowY = Double.infinity
        var highX = -Double.infinity, highY = -Double.infinity
        for stroke in input { for p in stroke {
            lowX = min(lowX, Double(p.x)); highX = max(highX, Double(p.x))
            lowY = min(lowY, Double(p.y)); highY = max(highY, Double(p.y))
        }}
        let halfSpan = max(highX - lowX, highY - lowY) * 0.5
        guard halfSpan.isFinite, halfSpan > 0 else { return nil }
        let cx = lowX + (highX - lowX) * 0.5
        let cy = lowY + (highY - lowY) * 0.5
        var result: [[SIMD2<Float>]] = []
        for stroke in input {
            var clean: [SIMD2<Float>] = []
            for p in stroke {
                let q = SIMD2(Float((Double(p.x) - cx) / halfSpan), Float((Double(p.y) - cy) / halfSpan))
                if clean.last.map({ simd_length(q - $0) >= 0.00001 }) ?? true { clean.append(q) }
            }
            guard clean.count >= 2 else { return nil }
            result.append(clean)
        }
        return result
    }

    private static func roundCorners(_ points: [SIMD2<Float>], allowClosure: Bool) -> [SIMD2<Float>] {
        guard points.count > 2 else { return points }
        let closed = allowClosure && simd_length(points[0] - points.last!) < 0.00005
        let core = closed ? Array(points.dropLast()) : points
        guard core.count >= 3 else { return points }
        var output: [SIMD2<Float>] = []
        func append(_ p: SIMD2<Float>) {
            if output.last.map({ simd_length($0 - p) > 0.000001 }) ?? true { output.append(p) }
        }
        for i in core.indices {
            let v = core[i]
            if !closed && (i == 0 || i == core.count - 1) { append(v); continue }
            let previous = core[(i + core.count - 1) % core.count]
            let next = core[(i + 1) % core.count]
            let a = v - previous, b = next - v
            let al = simd_length(a), bl = simd_length(b)
            guard al > 0.00001, bl > 0.00001 else { append(v); continue }
            let dot = simd_dot(a / al, b / bl)
            if dot > 0.995 { append(v); continue }
            // Trim at most 35% of either neighbouring edge so consecutive
            // rounded corners cannot overrun one another.
            let trim = min(0.085, al * 0.35, bl * 0.35)
            let enter = v - a / al * trim
            let leave = v + b / bl * trim
            append(enter)
            let steps = max(4, Int(ceil(trim * 2 / 0.004)))
            for j in 1...steps {
                let t = Float(j) / Float(steps), s = 1 - t
                append(enter * (s * s) + v * (2 * s * t) + leave * (t * t))
            }
        }
        if closed, let first = output.first { append(first) }
        return output
    }

    private static func shapePoints(_ shape: Shape) -> [SIMD2<Float>] {
        if shape == .star {
            var points: [SIMD2<Float>] = []
            for i in 0..<10 {
                let a = Float.pi * 0.5 - Float(i) * Float.pi / 5
                let r: Float = i.isMultiple(of: 2) ? 1 : 0.45
                points.append(SIMD2(r * cos(a), r * sin(a)))
            }
            points.append(points[0]); return points
        }
        let count = 260
        var output: [SIMD2<Float>] = []
        for i in 0...count {
            let u = Float(i) / Float(count), t = 2 * Float.pi * u
            let p: SIMD2<Float>
            switch shape {
            case .circle: p = SIMD2(cos(t), sin(t))
            case .heart:
                let x = sin(t)
                p = SIMD2(16 * x*x*x, 13*cos(t) - 5*cos(2*t) - 2*cos(3*t) - cos(4*t))
            case .infinity: p = SIMD2(cos(t), 0.53 * sin(2*t))
            case .spiral:
                let r = 0.07 + 0.93 * u
                let angle = 3.5 * Float.pi * u
                p = SIMD2(r * cos(angle), r * sin(angle))
            case .star: p = .zero
            }
            output.append(p)
        }
        if shape != .spiral { output[output.count - 1] = output[0] }
        return output
    }

    private static func glyphContours(_ glyph: String, code: UniChar, han: Bool) -> [[SIMD2<Float>]]? {
        let preferred = CTFontCreateWithName((han ? "PingFangSC-Regular" : "HelveticaNeue") as CFString, 1000, nil)
        let font = CTFontCreateForString(preferred, glyph as CFString, CFRange(location: 0, length: 1))
        var character = code
        var index: CGGlyph = 0
        guard CTFontGetGlyphsForCharacters(font, &character, &index, 1), index != 0,
              let path = CTFontCreatePathForGlyph(font, index, nil) else { return nil }
        return flatten(path)
    }

    private static func flatten(_ path: CGPath) -> [[SIMD2<Float>]]? {
        var contours: [[SIMD2<Float>]] = []
        var active: [SIMD2<Float>] = []
        var valid = true
        var pointCount = 0
        func vec(_ p: CGPoint) -> SIMD2<Float> { SIMD2(Float(p.x), Float(p.y)) }
        func append(_ p: SIMD2<Float>) {
            if active.last.map({ simd_length(p - $0) > 0.00001 }) ?? true {
                active.append(p); pointCount += 1
                if pointCount > 4096 { valid = false }
            }
        }
        func finish() {
            if active.count >= 2 {
                contours.append(active)
                if contours.count > 24 { valid = false }
            }
            active = []
        }
        func quad(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, _ depth: Int) {
            guard valid else { return }
            let flat = simd_length(b - (a + c)*0.5)
            if flat < 0.6 || depth >= 11 { append(c); return }
            let ab = (a+b)*0.5, bc = (b+c)*0.5, m = (ab+bc)*0.5
            quad(a,ab,m,depth+1); quad(m,bc,c,depth+1)
        }
        func cubic(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, _ d: SIMD2<Float>, _ depth: Int) {
            guard valid else { return }
            let flat = max(simd_length(b - (a*2 + d)/3),simd_length(c - (a + d*2)/3))
            if flat < 0.6 || depth >= 11 { append(d); return }
            let ab=(a+b)*0.5, bc=(b+c)*0.5, cd=(c+d)*0.5
            let abc=(ab+bc)*0.5, bcd=(bc+cd)*0.5, m=(abc+bcd)*0.5
            cubic(a,ab,abc,m,depth+1); cubic(m,bcd,cd,d,depth+1)
        }
        path.applyWithBlock { element in
            guard valid else { return }
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                finish(); append(vec(e.points[0]))
            case .addLineToPoint: append(vec(e.points[0]))
            case .addQuadCurveToPoint:
                if let a = active.last { quad(a, vec(e.points[0]), vec(e.points[1]), 0) } else { valid = false }
            case .addCurveToPoint:
                if let a = active.last { cubic(a, vec(e.points[0]), vec(e.points[1]), vec(e.points[2]), 0) } else { valid = false }
            case .closeSubpath:
                if let p=active.first { append(p) }; finish()
            @unknown default: valid = false
            }
        }
        finish()
        return valid && !contours.isEmpty ? contours : nil
    }
}
