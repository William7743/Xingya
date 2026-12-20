import SceneKit
import Cocoa
import simd
func emissive(_ n:N,_ col:Int,_ alpha:G){
    guard let g=n.geometry else{return}
    let m=SCNMaterial();m.lightingModel = .constant;m.isDoubleSided=true;m.diffuse.contents=rgb(col,alpha)
    m.blendMode = .alpha;m.writesToDepthBuffer=false;g.firstMaterial=m
}
func runOrbit(_ n:N,_ seconds:Double,_ reverse:Bool=false){
    let a=SCNAction.rotateBy(x:0,y:G(2*pi)*(reverse ? -1:1),z:0,duration:seconds)
    n.runAction(.repeatForever(a))
}
func star(_ root:N,_ position:V,_ r:Float,_ color:Int){
    let n=child(root,position)
    let b=SCNBillboardConstraint();n.constraints=[b]
    orb(n,.zero,V(repeating:r*0.28),0xffffff)
    for i in 0..<2 {
        let arm=orb(n,.zero,V(0.094*r,(i==0 ? 1.36:0.89)*r,0.11*r),color)
        arm.eulerAngles.z=G(i)*1.5708
        emissive(arm,color,0.94)
    }
    emissive(orb(n,.zero,V(repeating:r*0.65),color),color,0.28)
    emissive(orb(n,.zero,V(repeating:r*1.3),color),color,0.045)
    let up=SCNAction.scale(to:1.33,duration:1.24)
    up.timingMode = .easeInEaseOut
    n.runAction(.repeatForever(.sequence([up,.scale(to:0.73,duration:1.72)])))
}
extension Avatar {
    func cosmos(){
        let root=child(scene.rootNode,V(0,0.024,0));root.simdScale=V(repeating:0.83);root.name="银河"
        let url=resourceURL.deletingLastPathComponent().appendingPathComponent("Galaxy.png")
        if let img=NSImage(contentsOf:url) {
            let g=SCNPlane(width:1.81,height:2.29)
            let n=child(root,V(0,1.14,-1.24),g)
            let m=SCNMaterial();m.diffuse.contents=img;m.lightingModel = .constant;m.writesToDepthBuffer=false
            m.transparency=0.96;m.transparencyMode = .aOne
            m.shaderModifiers=[.fragment:"""
            #pragma transparent
            #pragma body
            float2 uv = _surface.diffuseTexcoord;
            float2 q = (uv - 0.5) * 2.0;
            float d = length(q);
            float edge = 1.0 - smoothstep(0.69, 1.0, d);
            float core = 1.0 - smoothstep(0.38, 0.96, d);
            float3 original = _output.color.rgb;
            float lum = dot(original, float3(0.299,0.587,0.114));
            float3 mist = original * float3(0.14,0.23,0.53);
            float3 space = float3(0.003,0.004,0.022);
            float dust = _output.color.a;
            float3 c = space + mist * dust * dust * 0.60 + float3(0.12,0.27,0.58)*pow(lum,8.0)*dust;
            float a = edge * max(core * 0.88, min(0.96,dust*1.08));
            _output.color = float4(c*a,a);
            """]
            g.firstMaterial=m;n.renderingOrder = -50
            let a=SCNAction.fadeOpacity(to:0.80,duration:4),b=SCNAction.fadeOpacity(to:1,duration:4)
            n.runAction(.repeatForever(.sequence([a,b])))
        }
        var seed:UInt64=107
        func random()->Float{seed=seed &* 6364136223846793005 &+ 1;return Float(seed>>40)/16777216}
        for i in 0..<3 {
            let pivot=child(root,V(0,Float(i)*0.469+0.563,0))
            pivot.simdEulerAngles=V(0.27+Float(i)*0.075,0,i==1 ? 0.37:-0.37)
            let orbit=child(pivot)
            let r:Float=[0.56,0.724,0.598][i]
            for j in 0..<16 {
                let a=(Float(j)+random())*2*pi/16
                let p=V(cos(a)*r,(random()-0.5)*0.088,sin(a)*r)
                let c=[0xffaada,0xa1eaff,0xffefad,0xffffff][j%4]
                if j%4==0 {star(orbit,p,0.019+0.012*random(),c)}
                else {
                    let dot=orb(orbit,p,V(repeating:0.003+random()*0.006),c)
                    emissive(dot,c,0.89)
                }
            }
            runOrbit(orbit,14+Double(i)*5,i==1)
        }
    }
}
