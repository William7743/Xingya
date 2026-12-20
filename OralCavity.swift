import Cocoa
import SceneKit
import simd

// Compact internal geometry. Every surface starts behind the closed lip mesh.
// Authored in the same millimetre reference coordinates as Model/main.swift.
extension Avatar {
    var oralSurfaces:[SCNNode] {
        [self["head"].childNode(withName:"口腔",recursively:false),
         self["jaw"].childNode(withName:"口腔·舌面",recursively:false)].compactMap{$0}
    }
    func installOralCavity() {
        let interior=N();interior.name="口腔";self["head"].addChildNode(interior)
        func material(_ color:Int,_ specular:Int=0)->SCNMaterial {
            let m=SCNMaterial();m.lightingModel = .blinn
            m.diffuse.contents=rgb(color);m.specular.contents=rgb(specular)
            m.shininess=0.18;m.isDoubleSided=true
            return m
        }
        func put(_ geometry:SCNGeometry,_ p:V,_ parent:String,_ material:SCNMaterial)->N {
            let node=N(geometry:geometry);geometry.firstMaterial=material
            node.simdPosition=V(p.x,1766-p.y,p.z)*0.001-rest(parent)
            (parent == "head" ? interior:self[parent]).addChildNode(node);return node
        }
        let cavity=SCNSphere(radius:1);cavity.segmentCount=40
        let chamber=put(cavity,V(0,213,68),"head",material(0x1a080c))
        chamber.name="口腔内壁";chamber.simdScale=V(0.027,0.017,0.020)
        let enamel=material(0xbfb5a5,0x151311)
        let teeth=N()
        for i in 0..<6 {
            let x=(Float(i)-2.5)*4.3
            let lateral=abs(x)/13
            let tooth=SCNBox(width:0.00425,height:CGFloat(0.0047-0.0005*lateral),length:0.003,chamferRadius:0.00035)
            tooth.chamferSegmentCount=3
            let n=put(tooth,V(x,212.2+0.4*lateral,93-6*lateral*lateral),"head",enamel)
            n.name="上齿\(i)";n.simdEulerAngles.y = x/13*0.20
            n.removeFromParentNode();teeth.addChildNode(n)
        }
        interior.addChildNode(teeth.flattenedClone())
        let tongue=SCNSphere(radius:1);tongue.segmentCount=24
        let t=put(tongue,V(0,211,85),"jaw",material(0x633139,0x151012))
        t.name="口腔·舌面";t.simdScale=V(0.013,0.003,0.008)
    }
}
