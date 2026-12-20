import Foundation

/// Coupling between contact events in the posed body and *named* ascending
/// cells in the v783 volume. Counters are in 2 ms integration ticks. Deliver
/// the same pulse area at 30 or 60 fps, also when rendering stalls for a frame.
struct AfferentBridge {
    private var opticL=0,opticR=0
    /// Corresponding DNg02 voltages on the two sides of this one brain.
    private(set) var motorL:Float=0,motorR:Float=0
    /// The character's anatomical sides receive a contralateral motor bias.
    var wingLeft:Float {min(1,motorR*5.5)}
    var wingRight:Float {min(1,motorL*5.5)}
    mutating func opticMotion(_ side:Int) {
        if side<=0 {opticL=50}
        if side>=0 {opticR=50}
    }
    private var feetL=0,feetR=0,touchL=0,touchR=0
    private var coolL:Float=0,coolR:Float=0,coolEdge:Float=0,gate:Float=0
    private(set) var footLeft:Float=0,footRight:Float=0,reverse:Float=0
    private(set) var edgeSign:Float=0
    private(set) var leftEvents=0,rightEvents=0,edgeEvents=0
    var injecting:Bool {feetL+feetR+touchL+touchR+opticL+opticR>0}
    var active:Bool { injecting || max(footLeft,footRight,reverse,motorL,motorR)>0.003 }
    mutating func decay(_ dt:Float) {
        let h=min(0.25,max(0,dt))
        coolL=max(0,coolL-h);coolR=max(0,coolR-h)
        coolEdge=max(0,coolEdge-h);gate=max(0,gate-h)
        motorL*=exp(-h*5.0);motorR*=exp(-h*5.0)
        if motorL<0.001 {motorL=0}
        if motorR<0.001 {motorR=0}
        let foot=exp(-h*11.8)
        footLeft*=foot;footRight*=foot;reverse*=exp(-h*5.2)
        if footLeft<0.002 {footLeft=0}
        if footRight<0.002 {footRight=0}
        if reverse<0.002 {reverse=0}
    }
    @discardableResult mutating func contact(_ left:Bool,_ right:Bool,_ edge:Int)->Bool {
        var changed=false
        if left && coolL<=0 {feetL=50;coolL=0.13;leftEvents+=1;changed=true}
        if right && coolR<=0 {feetR=50;coolR=0.13;rightEvents+=1;changed=true}
        if edge != 0 && coolEdge<=0 {
            if edge<0 {touchL=50}else{touchR=50}
            edgeSign=edge<0 ? -1:1
            coolEdge=0.78;gate=0.32;edgeEvents+=1;changed=true
        }
        return changed
    }
    mutating func inject(_ d:inout FlyDrive,_ steps:Int) {
        func rate(_ count:inout Int,_ hz:Float)->Float {
            guard count>0,steps>0 else{return 0}
            let n=min(steps,count);count-=n
            return hz*Float(n)/Float(steps)
        }
        d.flowL=rate(&opticL,40);d.flowR=rate(&opticR,40)
        d.footL=rate(&feetL,84);d.footR=rate(&feetR,84)
        d.touchL=rate(&touchL,112);d.touchR=rate(&touchR,112)
    }
    mutating func read(_ a:FlyActivity) {
        // The amplitudes are measured in AN targets in the graph. A disconnected
        // graph has zero return even while we deliver the identical foot stimulus.
        // Peak hold and release for an analogue display. Do not count a
        // sub-threshold depolarization as an emitted spike.
        motorL=max(motorL,limit(a.wingVoltageL,0,1))
        motorR=max(motorR,limit(a.wingVoltageR,0,1))
        if a.ankleL>0 {footLeft=max(footLeft,min(1,max(0,a.returnL*1.85)))}
        if a.ankleR>0 {footRight=max(footRight,min(1,max(0,a.returnR*1.85)))}
        if gate>0 && a.obstacleL+a.obstacleR>0 && a.backward>0 {
            reverse=max(reverse,min(1,Float(a.backward)*0.46))
        }
    }
}
