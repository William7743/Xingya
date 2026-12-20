import SceneKit

/// This same path is used for the desktop window, offscreen replay and tests.
final class EmbodiedMotor {
    private unowned let body:Avatar
    let cerebellar=CerebellarPredictor()
    let cord:SpinalCord,eyes=Oculomotor(),balance=PosturalBalance()
    init(_ a:Avatar){body=a;cord=SpinalCord(a)}
    @discardableResult func step(_ requested:Frame,feedback:AfferentBridge,manual:Bool,still:Bool=false,post:((Frame)->Void)?=nil)->Frame {
        let gaze=eyes.step(requested,manual:manual,still:still)
        var f=cord.drive(gaze,feedback:feedback,manual:manual,still:still)
        cerebellar.apply(&f,manual:manual,still:still)
        body.draw(f);post?(f)
        balance.sense(body,f)
        cerebellar.observe(body,f,balance)
        cord.balanceBias=balance.bias
        cord.balanceLean=balance.lean
        cord.instability=balance.instability
        cord.sense(body,f)
        return f
    }
}
