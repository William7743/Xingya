import Foundation
import Vision

/// A derived local pose description. No image, source coordinates, hand
/// identity or absolute hand size survives this representation.
struct GestureCode: Equatable {
    fileprivate static let digits=5
    fileprivate static let perDigit=7
    fileprivate static let count=45
    fileprivate let values:[Float]

    private typealias Joint=VNHumanHandPoseObservation.JointName
    private struct Vec {
        let x:Double,y:Double
        init(_ x:Double,_ y:Double){self.x=x;self.y=y}
        init(_ p:CGPoint){x=Double(p.x);y=Double(p.y)}
        static func -(a:Vec,b:Vec)->Vec{Vec(a.x-b.x,a.y-b.y)}
        static func +(a:Vec,b:Vec)->Vec{Vec(a.x+b.x,a.y+b.y)}
        static func *(a:Vec,b:Double)->Vec{Vec(a.x*b,a.y*b)}
        var length:Double{hypot(x,y)}
        func dot(_ b:Vec)->Double{x*b.x+y*b.y}
    }
    private static let joints:[[Joint]]=[
        [.thumbCMC,.thumbMP,.thumbIP,.thumbTip],
        [.indexMCP,.indexPIP,.indexDIP,.indexTip],
        [.middleMCP,.middlePIP,.middleDIP,.middleTip],
        [.ringMCP,.ringPIP,.ringDIP,.ringTip],
        [.littleMCP,.littlePIP,.littleDIP,.littleTip]
    ]
    private static func bounded(_ x:Double,_ lower:Double,_ upper:Double)->Double {
        min(upper,max(lower,x))
    }

    /// Supply the joint dictionary from exactly one detected hand. A single
    /// joint dictionary by itself does not identify the number of hands in a
    /// frame; the caller must require the Vision result count to be one.
    static func read(_ points:[VNHumanHandPoseObservation.JointName:VisionHandPoint])->GestureCode? {
        let required=[Joint.wrist]+joints.flatMap{$0}
        let confidences=required.compactMap{points[$0]?.confidence}
        guard confidences.count==required.count,
              confidences.allSatisfy({$0.isFinite && $0>=0.45 && $0<=1}),
              confidences.reduce(0,+)/Double(required.count)>=0.60 else{return nil}
        func point(_ joint:Joint)->Vec? {
            guard let p=points[joint],p.confidence.isFinite,p.confidence>=0.45,p.confidence<=1,
                  p.point.x.isFinite,p.point.y.isFinite,abs(p.point.x)<8,abs(p.point.y)<2 else{return nil}
            return Vec(p.point)
        }
        guard let wrist=point(.wrist),let middle=point(.middleMCP),
              let index=point(.indexMCP),let little=point(.littleMCP) else{return nil}
        let axis=middle-wrist
        let scale=axis.length
        // The central palm ray must remain visible and adequately resolved.
        guard scale>=0.014,scale<=1.2 else{return nil}
        let y=axis*(1/scale)
        var x=Vec(y.y,-y.x)
        let span=index-little
        // Orient the transverse ray toward the index finger on either hand.
        let across=span.dot(x)/scale
        guard abs(across)>=0.32,abs(across)<=1.75,span.length/scale<=1.85 else{return nil}
        if across<0{x=x*(-1)}
        func local(_ p:Vec)->Vec {
            let q=p-wrist
            return Vec(q.dot(x)/scale,q.dot(y)/scale)
        }
        var fingers=[[Vec]]()
        for names in joints {
            var finger=[Vec]()
            for joint in names {
                guard let p=point(joint) else{return nil}
                let q=local(p)
                guard q.length<=3.1 else{return nil}
                finger.append(q)
            }
            fingers.append(finger)
        }
        // The four knuckles must have their expected ordering and plausible
        // position along the palm. Severe edge-on views are rejected.
        for i in 1...4 {
            let base=fingers[i][0]
            guard base.y>=0.42,base.y<=1.45 else{return nil}
            if i<4 && base.x-fingers[i+1][0].x<0.025{return nil}
        }
        let thumbBase=fingers[0][0]
        guard abs(thumbBase.x)<=1.25,thumbBase.y>=(-0.20),thumbBase.y<=1.12 else{return nil}

        var result=[Float]()
        result.reserveCapacity(count)
        for finger in fingers {
            let a=finger[1]-finger[0],b=finger[2]-finger[1],c=finger[3]-finger[2]
            let lengths=[a.length,b.length,c.length]
            guard let shortest=lengths.min(),let longest=lengths.max(),
                  shortest>=0.038,longest<=0.94,longest/shortest<=5.0 else{return nil}
            let path=lengths.reduce(0,+)
            guard path<=2.05 else{return nil}
            let reach=finger[3]-finger[0]
            // Extension, net direction, proximal direction and two bend
            // cosines. All are dimensionless or relative to that digit's
            // observed path. No global coordinates are retained.
            let measures=[
                bounded(reach.length/path,0,1),
                bounded(reach.x/path,-1,1),bounded(reach.y/path,-1,1),
                bounded(a.x/lengths[0],-1,1),bounded(a.y/lengths[0],-1,1),
                bounded(a.dot(b)/(lengths[0]*lengths[1]),-1,1),
                bounded(b.dot(c)/(lengths[1]*lengths[2]),-1,1)
            ]
            result.append(contentsOf:measures.map(Float.init))
        }
        // Tip separation captures relative spread, crossing and near-contact
        // (including thumb/index pinch), independently of global hand size.
        for i in 0..<digits {
            for j in i+1..<digits {
                let spacing=(fingers[i][3]-fingers[j][3]).length
                result.append(Float(bounded(spacing/2.7,0,1)))
            }
        }
        guard validVector(result) else{return nil}
        return GestureCode(values:result)
    }

    fileprivate static func validVector(_ v:[Float])->Bool {
        guard v.count==count,v.allSatisfy({$0.isFinite && $0>=(-1.00001) && $0<=1.00001}) else{return false}
        for i in 0..<digits {
            let k=i*perDigit
            let reach=v[k],net=hypot(v[k+1],v[k+2]),proximal=hypot(v[k+3],v[k+4])
            guard reach>=0,net<=reach+0.025,proximal>=0.75,proximal<=1.0001 else{return false}
        }
        return v[(digits*perDigit)...].allSatisfy{$0>=0}
    }

    fileprivate static func distance(_ a:[Float],_ b:[Float])->Float {
        let weight:[Float]=[2.2,1.4,1.4,0.7,0.7,1.3,1.1]
        let total=weight.reduce(0,+)
        var largest:Float=0,sum:Float=0
        for digit in 0..<digits {
            var d:Float=0
            for f in 0..<perDigit {
                let diff=a[digit*perDigit+f]-b[digit*perDigit+f]
                d+=weight[f]*diff*diff
            }
            let rms=sqrt(d/total)*0.5
            largest=max(largest,rms)
            sum+=rms*rms
        }
        var contacts:Float=0
        for i in digits*perDigit..<count {
            let d=a[i]-b[i];contacts+=d*d
        }
        // The maximum digit term prevents a change in only one finger from
        // being averaged away. The remaining two terms are fixed norms.
        return 0.48*largest+0.32*sqrt(sum/Float(digits))+0.20*sqrt(contacts/10)
    }
}

/// One locally trained radial-basis neuron. Its center is a derived pose
/// feature vector, not a source image or an absolute landmark coordinate set.
struct GestureUnit: Codable, Equatable {
    // The support threshold defines template conflicts. Recognition can use
    // the smaller interior together with repeated-observation agreement.
    static let threshold:Float=0.72
    static let triggerThreshold:Float=0.80
    static let minimumFrames=4
    private static let minimumRadius:Float=0.045
    private static let maximumRadius:Float=0.105
    private let schema:Int
    private let center:[Float]
    private let radius:Float
    private let samples:Int

    var valid:Bool {
        schema==1 && GestureCode.validVector(center) &&
        radius.isFinite && radius>=Self.minimumRadius && radius<=Self.maximumRadius &&
        samples>=Self.minimumFrames && samples<=32
    }
    static func trained(_ observations:[GestureCode])->GestureUnit? {
        let n=observations.count
        guard n>=minimumFrames,n<=32,observations.allSatisfy({GestureCode.validVector($0.values)}) else{return nil}
        var mean=[Float](repeating:0,count:GestureCode.count)
        for code in observations {for i in mean.indices {mean[i]+=code.values[i]/Float(n)}}
        var spread:Float=0
        for code in observations {
            spread=max(spread,GestureCode.distance(code.values,mean))
        }
        // An inconsistent sequence is more likely two poses or unreliable
        // landmarks. Ask for another set instead of fitting a broad template.
        guard spread<=0.060 else{return nil}
        for i in 0..<n {
            for j in i+1..<n where GestureCode.distance(observations[i].values,observations[j].values)>0.115 {
                return nil
            }
        }
        let radius=min(maximumRadius,max(minimumRadius,0.030+1.50*spread))
        let result=GestureUnit(schema:1,center:mean,radius:radius,samples:n)
        return result.valid ? result:nil
    }
    func response(_ gesture:GestureCode)->Float {
        guard valid,GestureCode.validVector(gesture.values) else{return 0}
        let d=GestureCode.distance(center,gesture.values)/radius
        guard d<3.5 else{return 0}
        // At the learned support radius the response equals the threshold.
        return max(0,min(1,exp(log(Self.threshold)*d*d)))
    }
    func conflicts(_ other:GestureUnit)->Bool {
        guard valid,other.valid else{return true}
        // The fixed distance is a sum of norms, so overlapping threshold
        // supports need to be separated conservatively.
        return GestureCode.distance(center,other.center)<=radius+other.radius+0.006
    }
}
