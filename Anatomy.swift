import Foundation
import simd

// Bind poses are measured in millimetres from the top centre of the orthographic
// reference. Keep the same rest space for the model compiler, IK and SceneKit.
struct BodyMap {
    typealias Vec=SIMD3<Float>
    struct Bone {
        let name:String,parent:Int,origin:Vec
    }
    var bones=[Bone]()
    var indices=[String:Int]()
    subscript(_ name:String)->Int {
        guard let i=indices[name] else{fatalError("Unknown anatomical landmark: "+name)}
        return i
    }
    mutating func bone(_ name:String,_ parent:String,_ x:Float,_ y:Float,_ z:Float){
        let up=parent.isEmpty ? -1:self[parent]
        precondition(indices[name]==nil);indices[name]=bones.count
        bones.append(Bone(name:name,parent:up,origin:Vec(x,1766-y,z)*0.001))
    }
    static let spineNames:[String]=["L5", "L4", "L3", "L2", "L1", "T12", "T11", "T10", "T9", "T8", "T7", "T6", "T5", "T4", "T3", "T2", "T1", "C7", "C6", "C5", "C4", "C3", "C2", "C1"]
    static let spineHeights:[Float]=[681,658,635,612,589,566,544,522,500,478,456,434,412,390,368,346,324,304,289,274,259,244,229,214]
    static let toeNames=["hallux","toe2","toe3","toe4","toe5"]
    static let footX:[Float]=[-35,-15,3,19,34]
    static let toeLength:[Float]=[65,62,54,47,40]
    static func toeCount(_ i:Int)->Int {i==0 ? 2:3}
    static let prefixes=["R.","L."]
    init(){
        bone("pelvis","",0,748,0)
        var prev="pelvis"
        for (i,key) in Self.spineNames.enumerated(){
            let offset:Float = i<5 ? -8+Float(i)*2:i<17 ? -24*sin(Float(i-4)/13*Float.pi):2
            bone(key,prev,0,Self.spineHeights[i],offset);prev=key
        }
        bone("head","C1",0,198,3)
        bone("jaw","head",0,170,17)
        for (i,p) in Self.prefixes.enumerated(){
            let s:Float=i==0 ? -1:1
            bone(p+"eye","head",s*31,151,79)
            bone(p+"lid","head",s*31,152,85)
            bone(p+"lip","head",s*21,207,84)
            bone(p+"clavicle","T1",s*25,321,-4)
            bone(p+"scapula",p+"clavicle",s*108,329,-22)
            bone(p+"shoulder",p+"scapula",s*154,356,0)
            bone(p+"elbow",p+"shoulder",s*221,565,2)
            bone(p+"radius",p+"elbow",s*263,676,8)
            bone(p+"wrist",p+"radius",s*306,794,14)
            bone(p+"hip","pelvis",s*86,748,0)
            bone(p+"knee",p+"hip",s*120,1146,27)
            bone(p+"ankle",p+"knee",s*150,1610,0)
            bone(p+"subtalar",p+"ankle",s*150,1650,0)
            for k in 0..<5 {
                let len=Self.toeLength[k]
                var last=p+"subtalar"
                let n=Self.toeCount(k)
                for seg in 0..<n {
                    let name=p+Self.toeNames[k]+"."+String(seg+1)
                    bone(name,last,s*(150+Self.footX[k]),1705,112+Float(seg)*len/Float(n))
                    last=name
                }
            }
            for j in 0..<6 {
                let x:[Float]=[76,110,124,143,157,164]
                let z:[Float]=[-58,-92,-128,-158,-189,-210]
                bone(p+"tail"+String(j), j==0 ? "head":p+"tail"+String(j-1),s*x[j],33+Float(j)*94,z[j])
            }
        }
        precondition(bones.count<=255)
    }
}
