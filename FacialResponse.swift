import SceneKit
import simd

/// Small, real skin deformations for the existing Xingya rig. Four added bones,
/// no new geometry, texture, draw call, shader or per-frame mesh rewriting.
/// Install once after Avatar construction; update after Avatar.draw on its thread.
final class FacialResponse {
    struct Cues {
        var thinking:Float=0,puzzled:Float=0,listening:Float=0,heard:Float=0
    }
    private var nodes=[SCNNode](),origins=[SIMD3<Float>]()
    private var state=SIMD4<Float>.zero,smile:Float=0,lastTime:Float = -.infinity
    private(set) var affectedVertices=0
    private(set) var skippedVertices=0
    private(set) var output=[SIMD3<Float>](repeating:.zero,count:4)

    init?(_ avatar:Avatar){
        guard let old=avatar.flesh.skinner,let geometry=avatar.flesh.geometry,
              let points=geometry.sources(for:.vertex).first,
              let inverse=old.boneInverseBindTransforms,
              old.bones.count==avatar.map.bones.count else{return nil}
        let head=avatar.map["head"]
        var ids=[SIMD4<UInt16>](),weights=[SIMD4<Float>]()
        ids.reserveCapacity(points.vectorCount);weights.reserveCapacity(points.vectorCount)
        let oldIDs=old.boneIndices,oldWeights=old.boneWeights
        var inverses=inverse
        for side in [-1,1] {
            for kind in 0..<2 {
                let origin=SIMD3<Float>(Float(side)*(kind==0 ? 32:38),1766-Float(kind==0 ? 134:173),kind==0 ? 95:96)*0.001
                let node=SCNNode();node.name="facial-response-\(side)-\(kind)"
                node.simdPosition=origin-avatar.rest("head")
                avatar["head"].addChildNode(node);nodes.append(node);origins.append(node.simdPosition)
                // Derive from the rig's actual head bind matrix, including its
                // accumulated spine translations, rather than assuming that
                // independently rounded reference coordinates are identical.
                var inverseLocal=matrix_identity_float4x4
                inverseLocal.columns.3=SIMD4<Float>(-node.simdPosition,1)
                let inverseBind=inverseLocal*simd_float4x4(inverse[head].scnMatrix4Value)
                inverses.append(NSValue(scnMatrix4:SCNMatrix4(inverseBind)))
            }
        }
        func bell(_ x:Float,_ c:Float,_ w:Float)->Float{let d=(x-c)/w;return exp(-d*d)}
        func smooth(_ value:Float)->Float{let x=min(1,max(0,value));return x*x*(3-2*x)}
        points.data.withUnsafeBytes { p in
            oldIDs.data.withUnsafeBytes { ii in
                oldWeights.data.withUnsafeBytes { ww in
                    for index in 0..<points.vectorCount {
                        let offset=points.dataOffset+index*points.dataStride
                        let x=p.loadUnaligned(fromByteOffset:offset,as:Float.self)*1000
                        let y=1766-p.loadUnaligned(fromByteOffset:offset+4,as:Float.self)*1000
                        let z=p.loadUnaligned(fromByteOffset:offset+8,as:Float.self)*1000
                        var v=ii.loadUnaligned(fromByteOffset:oldIDs.dataOffset+index*oldIDs.dataStride,as:SIMD4<UInt16>.self)
                        var w=ww.loadUnaligned(fromByteOffset:oldWeights.dataOffset+index*oldWeights.dataStride,as:SIMD4<Float>.self)
                        // The iris/eyelash strip (143...161 mm), lip seam, nose
                        // and silhouette are deliberately outside this support.
                        let side=x<0 ? 0:1,ax=abs(x)
                        let brow=bell(ax,32,16)*bell(y,134,7)*smooth((y-120)/4)*smooth((143-y)/4)
                        let cheek=bell(ax,38,16)*bell(y,173,10)*smooth((y-161)/5)*smooth((190-y)/7)
                        let gate=smooth((z-65)/18)*smooth((ax-10)/8)*smooth((65-ax)/9)
                        let kind=brow>cheek ? 0:1,amount=max(brow,cheek)*gate
                        if amount>0.0001,let h=(0..<4).first(where:{Int(v[$0])==head && w[$0]>0.001}) {
                            if let empty=(0..<4).first(where:{w[$0]<0.000001 && $0 != h}) {
                                let part=w[h]*amount
                                w[h]-=part;w[empty]=part;v[empty]=UInt16(old.bones.count+side*2+kind)
                                affectedVertices+=1
                            }else{skippedVertices+=1}
                        }
                        ids.append(v);weights.append(w)
                    }
                }
            }
        }
        let indexSource=SCNGeometrySource(data:ids.withUnsafeBytes{Data($0)},semantic:.boneIndices,vectorCount:ids.count,usesFloatComponents:false,componentsPerVector:4,bytesPerComponent:2,dataOffset:0,dataStride:8)
        let weightSource=SCNGeometrySource(data:weights.withUnsafeBytes{Data($0)},semantic:.boneWeights,vectorCount:weights.count,usesFloatComponents:true,componentsPerVector:4,bytesPerComponent:4,dataOffset:0,dataStride:16)
        let skin=SCNSkinner(baseGeometry:geometry,bones:old.bones+nodes,boneInverseBindTransforms:inverses,boneWeights:weightSource,boneIndices:indexSource)
        skin.skeleton=old.skeleton;avatar.flesh.skinner=skin
    }

    /// Existing jaw, phonetic round/wide, gaze and voluntary blinks remain in
    /// Avatar.expression. Context is explicit, never inferred from random noise.
    func update(_ f:Frame,cues:Cues=Cues(),enabled:Bool=true){
        func unit(_ x:Float)->Float{x.isFinite ? min(1,max(0,x)):0}
        let dt=f.dt.isFinite ? min(0.10,max(0,f.dt)):0
        if !enabled || f.sleep>0.15 || f.t<lastTime-0.05 {
            state = .zero;smile=0
        } else {
            let target=SIMD4<Float>(unit(cues.thinking),unit(cues.puzzled),unit(cues.listening),unit(cues.heard))
            for i in 0..<4 {
                let rate:Float=i==3 ? (target[i]>state[i] ? 24:7):(i==0 ? 7:10)
                state[i]+=(target[i]-state[i])*(1-exp(-dt*rate))
            }
            smile+=(unit(f["grin"])-smile)*(1-exp(-dt*12))
        }
        lastTime=f.t
        let think=state.x,puzzle=state.y,listen=state.z,heard=state.w
        let speech=unit(f.articulation),round=unit(f.mouthRound)
        for side in 0..<2 {
            let s:Float=side==0 ? -1:1
            // Up to ~2 mm; asymmetry is intentional and static per expression.
            let requestedLift=0.00030*smile+0.00035*listen+0.0011*heard+think*(side==0 ? -0.00035:0.00125)+puzzle*(side==0 ? 0.00090:0.00035)
            let browLift=min(0.002,max(-0.0006,requestedLift))
            let inward:Float = -s*(0.00045*puzzle+0.00018*think)
            let cheekLift=0.00115*smile*(1-0.35*speech)*(1-0.45*round)
            let b=side*2,c=b+1
            output[b]=SIMD3<Float>(inward,browLift,0)
            output[c]=SIMD3<Float>(s*0.00025*smile,cheekLift,0.00020*smile)
            nodes[b].simdPosition=origins[b]+output[b]
            nodes[b].simdOrientation=simd_quatf(angle:s*(-0.030*puzzle+0.014*think),axis:SIMD3<Float>(0,0,1))
            nodes[c].simdPosition=origins[c]+output[c]
        }
    }
}
