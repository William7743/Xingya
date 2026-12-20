import Cocoa
import SceneKit
import simd
let renderer=SCNRenderer(device:nil,options:nil)
let root=URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent()
let variant=CommandLine.arguments[1]
let avatar=Avatar()
avatar.scene.rootNode.childNode(withName:"银河",recursively:false)?.isHidden=true
avatar.scene.background.contents=rgb(0x1b202b)
let poses:[(String,Float,[String:Float])]=[
    ("front",0,[:]),("quarter",0.62,[:]),("side",1.25,[:]),
    ("speak",0.24,["jaw":0.8]),("down",0,["nod":0.44]),
    ("up",-0.15,["nod":-0.54]),("turn",-0.77,["nod":0.08,"grin":0.35]),
    ("downTurn",0.47,["nod":0.62,"jaw":0.63]),("smile",-0.24,["grin":0.60,"jaw":0.3])]
for (name,yaw,values) in poses {
    if CommandLine.arguments.count>2 && !CommandLine.arguments.dropFirst(2).contains(name){ continue }
    for i in 0..<120 {avatar.draw(Frame(t:Float(i)/60,dt:1/60,face:yaw,values:values))}
    avatar.camera.simdPosition=V(0,1.601,5);avatar.camera.camera!.orthographicScale=0.19
    SCNTransaction.flush();renderer.scene=avatar.scene;renderer.pointOfView=avatar.camera
    renderer.prepare(avatar.scene,shouldAbortBlock:nil)
    let shot=renderer.snapshot(atTime:2,with:NSSize(width:576,height:616),antialiasingMode:.multisampling4X)
    let data=NSBitmapImageRep(data:shot.tiffRepresentation!)!.representation(using:.png,properties:[:])!
    try! data.write(to:root.appendingPathComponent(variant+"-"+name+".png"))
    print(variant,name);fflush(stdout)
}
