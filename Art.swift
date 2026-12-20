import Cocoa
import QuartzCore
typealias G=CGFloat
typealias P=NSPoint
typealias R=NSRect
typealias C=NSColor
func rgb(_ hex:Int, _ a:G=1) -> C { C(srgbRed:G(hex>>16)/255,green:G(hex>>8 & 255)/255,blue:G(hex & 255)/255,alpha:a) }
let deep=rgb(0x191a25),milk=rgb(0xf5f5fa)
let resourceURL = (Bundle.main.resourceURL ?? URL(fileURLWithPath:FileManager.default.currentDirectoryPath)).appendingPathComponent("Poses.png")
var portraitMode:Bool {UserDefaults.standard.bool(forKey:"portraitMode")}
class Halo:NSView {
    private var previous=""
    func update(_ state:UInt8,_ size:NSSize) {
        let id="\(state)-\(size.height)-\(size.width)"
        if previous==id {return}
        previous=id
        wantsLayer=true
        guard let l=layer else{return}
        let awake=state != 3,work=state==4,lying=state==5
        CATransaction.begin();CATransaction.setDisableActions(true)
        l.sublayers=nil
        let tint=rgb(work ? 0x62ebff : awake ? 0xff91c1:0xbaacff)
        let rx=lying ? min(size.width*0.485,size.height*0.491):min(size.width-4,size.height*0.793)*(portraitMode ? 0.39:0.31),ry=rx*(lying ? 0.267:0.144)
        let path=CGPath(ellipseIn:R(x:size.width/2-rx,y:(lying ? size.height*0.293:14)-ry,width:rx*2,height:ry*2),transform:nil)
        let plate=CAShapeLayer();plate.path=path;plate.strokeColor=tint.cgColor;plate.lineWidth=1.2
        plate.fillColor=rgb(0x0b1428,0.5).cgColor;l.addSublayer(plate)
        let glow=CABasicAnimation(keyPath:"opacity");glow.fromValue=0.52;glow.toValue=1.0;glow.autoreverses=true
        glow.duration=work ? 0.8:2.8;glow.repeatCount = .infinity;plate.add(glow,forKey:"pulse")
        if awake {
            for i in 0..<(work ? 3:1) {
                let light=CALayer();light.bounds=R(x:0,y:0,width:3,height:3);light.cornerRadius=1.5
                light.backgroundColor=C.white.cgColor;light.shadowColor=tint.cgColor;light.shadowRadius=2;light.shadowOpacity=1;light.shadowOffset = .zero
                l.addSublayer(light)
                let orbit=CAKeyframeAnimation(keyPath:"position");orbit.path=path;orbit.duration=work ? 3:8;orbit.repeatCount = .infinity
                orbit.calculationMode = .paced;orbit.timeOffset=Double(i);light.add(orbit,forKey:"orbit")
            }
        }
        CATransaction.commit()
    }
}
