import SceneKit
import simd

extension Avatar {
    /// Optional, subtle portrait contrast. Reuses the existing four lights.
    /// Call once on the rendering/main thread when the appearance mode changes.
    func setPortraitLighting(_ enabled:Bool){
        for node in scene.rootNode.childNodes {
            guard let lamp=node.light else{continue}
            if lamp.type == .ambient {
                lamp.intensity=enabled ? 520:690
                lamp.color=rgb(enabled ? 0xf7f3f5:0xfff4ff)
            }else if node.simdPosition.z>0 {
                lamp.intensity=enabled ? 620:430
                lamp.color=rgb(enabled ? 0xfff5ee:0xfff6ee)
                // look(at:) preserves a little of the previous roll. Rebuild
                // the original orientation first so toggles never drift.
                node.simdPosition=V(-2.1,4,4)
                node.simdOrientation=simd_quatf(ix:0,iy:0,iz:0,r:1)
                node.look(at:SCNVector3(0,1,0))
                if enabled {
                    node.simdPosition=V(-2.6,3.8,4.6)
                    node.look(at:SCNVector3(0,1.45,0))
                }
            }else if node.simdPosition.x>0 {
                lamp.intensity=enabled ? 520:680
                lamp.color=rgb(enabled ? 0xb6d0f1:0x96bdff)
            }else {
                lamp.intensity=enabled ? 460:590
                lamp.color=rgb(enabled ? 0xf1abc8:0xff82b0)
            }
        }
    }
}
