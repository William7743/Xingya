import Foundation

/// A nonverbal orienting signal only. It cannot run a command or open a mic.
/// Each incoming callback updates a slow local noise estimate, with a short
/// decay once energy rises; word recognition still belongs to the ASR worker.
struct AcousticOnset {
    private var floor:Float=0.0022
    private var cooldown:Float=0
    mutating func feed(_ pcm:Data,rate:UInt32)->Float {
        guard rate>=8000,pcm.count>=256,pcm.count%4==0 else{return 0}
        let n=pcm.count/4
        let rms:Float=pcm.withUnsafeBytes { (bytes:UnsafeRawBufferPointer) in
            var sum:Float=0
            for i in stride(from:0,to:n,by:3){
                let v=bytes.loadUnaligned(fromByteOffset:4*i,as:Float.self)
                if v.isFinite {sum+=min(1,v*v)}
            }
            return sqrt(sum/Float((n+2)/3))
        }
        let seconds=Float(n)/Float(rate)
        cooldown=max(0,cooldown-seconds)
        let threshold=max(0.007,floor*3.6)
        let tau:Float=rms>threshold ? 3.9:0.62
        floor+=(min(0.055,rms)-floor)*(1-exp(-seconds/tau))
        guard rms>threshold,cooldown<=0 else{return 0}
        cooldown=0.146
        return min(1,0.48+0.28*rms/threshold)
    }
}
