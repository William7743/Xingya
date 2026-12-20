import Foundation
import simd

/// Transfer previously verified hand-contact demonstrations into candidates.
/// The new goal still has to pass the ordinary physical rehearsal before use.
enum SkillTransfer {
    private struct Contact {
        let side:String,part:String
        var id:String {side+"to"+part}
        var oppositeSide:String {side=="r" ? "l":"r"}
        var pointing:Bool {
            ["forehead","nose","chin",side+"shoulder"].contains(part)
        }
        var crossesBody:Bool {part.hasPrefix(oppositeSide)}
        var normal:SIMD3<Float> {
            // Crown contact approaches from above. The other supported
            // landmarks are their anterior surfaces.
            part=="head" ? SIMD3<Float>(0,1,0):SIMD3<Float>(0,0,1)
        }

        init?(_ id:String) {
            guard Score.goalKeys.contains(id),["r","l"].contains(String(id.prefix(1))) else{return nil}
            side=String(id.prefix(1));part=String(id.dropFirst(3))
            guard PracticeProblem.place[part] != nil,part != side+"hand",part != side+"elbow" else{return nil}
        }

        var mirrored:Contact {
            let reflected=Self.reflectedPart(part)
            return Contact(oppositeSide+"to"+reflected)!
        }

        static func reflectedPart(_ part:String)->String {
            if part.hasPrefix("l") {return "r"+part.dropFirst()}
            if part.hasPrefix("r") {return "l"+part.dropFirst()}
            return part
        }
    }

    // Skeletal positions provide the spatial neighborhood and the direction
    // in which an inherited intermediate waypoint should change. GoalSolver
    // still computes the actual surface contact on the rehearsing body.
    private static let map=BodyMap()
    private static func joint(_ name:String)->SIMD3<Float> {map.bones[map[name]].origin}
    private static func position(_ contact:Contact)->SIMD3<Float> {
        let head=joint("head")
        switch contact.part {
        case "head":return head+SIMD3<Float>(0,0.15,0)
        case "forehead":return head+SIMD3<Float>(0,0.08,0.10)
        case "nose":return head+SIMD3<Float>(0,0.02,0.12)
        case "chin":return head+SIMD3<Float>(0,-0.035,0.10)
        case "chest":return joint("T4")+SIMD3<Float>(0,0,0.14)
        case "belly":return joint("T12")+SIMD3<Float>(0,0,0.10)
        default:
            let prefix=contact.part.hasPrefix("r") ? "R.":"L."
            let part=String(contact.part.dropFirst())
            let bone=part=="hand" ? "wrist":part
            return joint(prefix+bone)+SIMD3<Float>(0,0,0.07)
        }
    }

    private static let armKeys:Set<String>=["shoulder","spread","elbow","twist","wrist","wristout","fist","thumb","index","middle","ring","little","splay"]
    private static let postureKeys:Set<String>=["shoulder","spread","elbow"]
    private static func encode(_ track:Track)->String {
        let start=track.t==0 ? Float(0):track.t
        let amplitude=track.a==0 ? Float(0):track.a
        return "\(track.key) \(start) \(track.d) \(amplitude) \(Int(track.n))"
    }
    private static func signature(_ code:String)->String? {
        guard let score=Score(code) else{return nil}
        return score.tracks.filter{$0.a != 0}.map(encode).sorted().joined(separator:";")
    }

    private static func reflect(_ track:Track)->Track? {
        let key=track.key,side=String(key.prefix(1))
        let other=side=="l" ? "r":"l"
        var mapped=key,amplitude=track.a
        if Score.goalKeys.contains(key) {
            mapped=other+"to"+Contact.reflectedPart(String(key.dropFirst(3)))
        } else if Score.offsetKeys.contains(key) {
            mapped=other+key.dropFirst()
            if key.hasSuffix("x") {amplitude = -amplitude}
        } else if key=="left" || key=="right" {
            mapped=key=="left" ? "right":"left"
        } else if ["l","r"].contains(side),Score.sidedJoints.contains(String(key.dropFirst())) || JointTracks.fingers.keys.contains(key) {
            mapped=other+key.dropFirst()
        } else if JointTracks.spine.keys.contains(key) {
            if key.hasSuffix("side") || key.hasSuffix("twist") {amplitude = -amplitude}
        } else if ["yaw","tilt","lean","chest"].contains(key) {
            amplitude = -amplitude
        } else if key=="wave" {mapped="rwave"}
        else if key=="curl" {mapped="lelbow"}
        else if !["nod","bend","neck","jaw","eyes","grin"].contains(key) {
            // A legacy unilateral `reach` has no corresponding right-arm
            // control. Do not turn a known demonstration into a partial one.
            return nil
        }
        return Track(key:mapped,t:track.t,d:track.d,a:amplitude,n:track.n)
    }

    private static func retarget(_ score:Score,source:Contact,goal:Contact)->(String,Float)? {
        let mirrored=source.side != goal.side
        let template=mirrored ? source.mirrored:source
        if template.part==goal.part {
            let original=score.tracks.filter{$0.a != 0}
            let reflected=original.compactMap(reflect)
            guard mirrored,reflected.count==original.count else{return nil}
            return ("@motion "+reflected.map(encode).joined(separator:";"),0)
        }
        let delta=position(goal)-position(template)
        let distance=simd_length(delta)
        guard distance<=0.36 else{return nil}
        let sameContact=template.pointing==goal.pointing
        let ownSpace=source.side+"tospace"
        let spaces=score.tracks.filter{$0.key==ownSpace && $0.a>0}
        // Reusing a direct anterior reach for an overhead contact, or a
        // same-side approach for an opposite limb, changes the approach
        // geometry materially. An unverified new finger-pointing posture is
        // also outside the demonstration's contact skill.
        guard simd_dot(template.normal,goal.normal)>0.5,
              !goal.pointing || template.pointing,
              !goal.crossesBody || template.crossesBody || !spaces.isEmpty else{return nil}
        var tracks=[Track]()

        for old in score.tracks where old.a != 0 {
            let key=old.key
            var mapped:String
            var amplitude=old.a
            if key==source.id {mapped=goal.id}
            else if key==ownSpace {mapped=goal.side+"tospace"}
            else if Score.offsetKeys.contains(key),key.hasPrefix(source.side) {
                guard spaces.contains(where:{max($0.t,old.t)<min($0.t+$0.d,old.t+old.d)}) else{continue}
                mapped=goal.side+key.dropFirst()
                if mirrored && key.hasSuffix("x") {amplitude = -amplitude}
            } else if key==(source.side=="r" ? "right":"left") {
                mapped=goal.side=="r" ? "right":"left"
            } else if key.hasPrefix(source.side) {
                let suffix=String(key.dropFirst())
                let allowed=armKeys.contains(suffix) || JointTracks.fingers.keys.contains(key)
                guard allowed && (sameContact || postureKeys.contains(suffix)) else{continue}
                mapped=goal.side+suffix
            } else {continue}
            tracks.append(Track(key:mapped,t:old.t,d:old.d,a:amplitude,n:old.n))
        }

        // Preserve the verified approach and retreat timing. Translate the
        // space waypoint halfway toward the new anatomical landmark. Only
        // alter offsets with the same envelope as that waypoint; a contact
        // track's coordinates are never biased to improve it.
        let keys=["x","y","z"]
        for space in spaces {
            for axis in 0..<3 {
                let key=goal.side+"off"+keys[axis]
                let adjustment=0.5*delta[axis]/0.45
                guard abs(adjustment)>0.018 else{continue}
                if let i=tracks.firstIndex(where:{$0.key==key && $0.t==space.t && $0.d==space.d && $0.n==space.n}) {
                    let original=tracks[i]
                    tracks[i]=Track(key:key,t:original.t,d:original.d,a:limit(original.a+adjustment,-1,1),n:original.n)
                } else if !tracks.contains(where:{$0.key==key && max($0.t,space.t)<min($0.t+$0.d,space.t+space.d)}) {
                    tracks.append(Track(key:key,t:space.t,d:space.d,a:limit(adjustment,-1,1),n:space.n))
                }
            }
        }
        let nonzero=tracks.filter{$0.a != 0}
        guard nonzero.contains(where:{$0.key != goal.id}) else{return nil}
        let program="@motion "+nonzero.map(encode).joined(separator:";")
        let penalty=distance+(sameContact ? 0:0.10)
        return (program,penalty)
    }

    static func candidates(for goal:PracticeProblem,from known:[VerifiedSkill])->[String] {
        guard goal.simple,goal.accepts(goal.script),let target=Contact(goal.id) else{return []}
        var seen=Set(([goal.script]+goal.alternatives()).compactMap(signature))
        var proposals=[(program:String,rank:Double)]()
        for skill in known.reversed() where skill.acceptable && skill.problem.id != goal.id {
            guard let source=Contact(skill.problem.id),let score=Score(skill.program),
                  let (program,penalty)=retarget(score,source:source,goal:target),goal.accepts(program) else{continue}
            let rank=skill.after.score-Double(penalty)*0.9
            guard let key=signature(program),!seen.contains(key) else{continue}
            proposals.append((program,rank))
        }
        proposals.sort{$0.rank>$1.rank}
        var result=[String]()
        for item in proposals {
            guard let key=signature(item.program),seen.insert(key).inserted else{continue}
            result.append(item.program)
            if result.count==2 {break}
        }
        return result
    }
}
