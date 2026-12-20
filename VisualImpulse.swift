import Foundation

/// The rate smoother uses the exact same decay in every region. Subtracting
/// what remains of the prior rate isolates the new weighted spikes in a batch.
/// This channel only adjusts eye/head targets. It never selects an action.
struct VisualImpulse {
    struct Response {
        var current:Float=0,weight:Float=0
        func target(_ slow:Float)->Float {slow+weight*(current-slow)}
        func blend(_ dt:Float)->Float {1-exp(-(12+14*weight)*dt)}
    }
    private var prior:Float=0,priorTotal:Float=0
    mutating func observe(_ areas:[CortexRegion],_ steps:Int,_ direction:Float)->Response{
        guard steps>=1,steps<=50,areas.count==95,direction.isFinite else{prior=0;priorTotal=0;return Response()}
        var left:Float=0,right:Float=0,n=0,m=0
        for a in areas where a.roles==1 {
            guard a.activity.isFinite && a.activity>=0 else{prior=0;priorTotal=0;return Response()}
            if a.side==2 {left+=a.activity;n+=1}
            if a.side==1 {right+=a.activity;m+=1}
        }
        guard n>0,m>0 else{prior=0;priorTotal=0;return Response()}
        let delta=right/Float(m)-left/Float(n),decay=powf(1-0.03149,Float(steps))
        let recent=(delta-prior*decay)/(1-decay)
        let total=right/Float(m)+left/Float(n)
        let combined=(total-priorTotal*decay)/(1-decay)
        prior=delta;priorTotal=total
        // Require strong lateral contrast so that a bilateral flash does not
        // pull gaze towards whichever population happened to fire more.
        guard steps>=6,abs(recent)>6,recent.isFinite,combined.isFinite,
              combined>0,abs(recent)>=0.48*combined else{return Response()}
        let evidence=min(1,(abs(recent)-6)/2.5)
        let signed=recent>0 ? direction:-direction
        let novelty=max(0,min(1,(0.35-signed)/0.35))
        return Response(current:min(1,max(-1,recent/12)),weight:evidence*novelty)
    }
}
