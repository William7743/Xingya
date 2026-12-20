// Port of the E-PG ring and steering comparator in CircuitGhost/drosophila-connectome-esp32
// src/main.cpp d7bf293c7025daf6182c9b61c0c72e19b2956e8f. MIT, see CircuitGhost-LICENSE.txt.
// Changes: desk-edge input, continuous actual-heading feedback in place of the
// simulated striped tunnel, fixed landmark weights, dt-corrected motor filtering.
import Foundation
import simd
struct Orientation {
    static let cells=(0..<16).map {V(cos(Float($0)*pi/8),sin(Float($0)*pi/8),0)}
    static let weights:[Float]=(0..<256).map { i in
        let delta=Float(i/16-i%16)*pi/8
        return 1.3*cos(delta)-0.35
    }
    var activity=cells.map{max(0,$0.x)*0.44}
    var previous=V.zero
    var lastHeading:Float=0,compass:Float=0,left:Float=0,right:Float=0,attention:Float=0,habituation:Float=0
    mutating func turn(_ current:Float,_ goal:Float,_ dt:Float)->Float {
        let velocity=limit(current-lastHeading,-0.22,0.22)
        lastHeading=current
        var sum:Float=0
        var center=V.zero
        var next=activity
        let landmark=V(cos(current),sin(current),0)
        for i in 0..<16 {
            var rec:Float=0
            for j in 0..<16 { rec+=Self.weights[i*16+j]*activity[j] }
            let shifted=activity[(i+(velocity>0 ? 15:1))%16]*abs(velocity)*3.3
            let input=simd_dot(landmark,Self.cells[i])
            let drive=activity[i]*0.35+rec*0.35+shifted*0.8
            next[i]=max(0,drive+0.48*input)
            sum+=next[i];center+=Self.cells[i]*next[i]
        }
        if sum>0.001 {
            for i in 0..<16 { activity[i]=next[i]*2.2/sum }
            compass=atan2(center.y,center.x)
        }
        let steer = -sin(compass-goal)*0.09
        let a=1-exp(-dt*32)
        right+=a*(max(0,steer)-right);left+=a*(max(0,-steer)-left)
        let error=goal-current
        let signedDrive=(right-left)*116+error*1.6
        if error*signedDrive<=0 {return current}
        return current+limit(signedDrive*dt,-abs(error),abs(error))
    }
    mutating func attend(_ x:Float,_ y:Float,_ dt:Float,_ signal:Bool)->Float {
        let p=V(x,y,0),novel=simd_length(p-previous)>8
        previous=p
        habituation+=((novel || signal ? 0:1)-habituation)*dt*(novel || signal ? 5:0.24)
        attention+=((1-habituation)-attention)*(1-exp(-dt*9))
        return 0.11+0.89*attention
    }
}
