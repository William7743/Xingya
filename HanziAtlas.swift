import Foundation

/// Ordered pen-down centerlines in an independently licensed local data file.
/// No font-outline reconstruction or fixed limb animation is needed for these.
struct HanziAtlas {
    private let bytes:Data
    let count:Int
    static let shared:HanziAtlas?=HanziAtlas(resourceURL.deletingLastPathComponent().appendingPathComponent("StarWriting/medians.xy"))
    init?(_ url:URL){
        guard let data=try? Data(contentsOf:url,options:.mappedIfSafe),data.count>=520,data.count<10_000_000,
              data.starts(with:Array("XY-STROKES v1\n".utf8)) else{return nil}
        let n=Self.word(data,508)
        guard n>0,n<=50_000,512+8*n<data.count else{return nil}
        self.bytes=data;count=n
    }
    private static func word(_ d:Data,_ i:Int)->Int{
        let lower=Int(d[i]) | (Int(d[i+1])<<8)
        let upper=Int(d[i+2]) | (Int(d[i+3])<<8)
        return lower | (upper<<16)
    }
    func strokes(_ text:String)->[[SIMD2<Float>]]? {
        guard text.unicodeScalars.count==1,let scalar=text.unicodeScalars.first else{return nil}
        let id=Int(scalar.value)
        var lo=0,hi=count
        while lo<hi {
            let guess=(lo+hi)/2,code=Self.word(bytes,512+guess*8)
            if code<id {lo=guess+1}else{hi=guess}
        }
        guard lo<count,Self.word(bytes,512+lo*8)==id else{return nil}
        var offset=Self.word(bytes,516+lo*8)
        let last=lo+1==count ? bytes.count:Self.word(bytes,524+lo*8)
        guard offset>=512+count*8,offset<last,last<=bytes.count else{return nil}
        let n=Int(bytes[offset]);offset+=1
        guard (1...45).contains(n) else{return nil}
        var result=[[SIMD2<Float>]]()
        func coordinate(_ i:Int)->Float{
            Float(bitPattern:UInt32(Self.word(bytes,i)))
        }
        for _ in 0..<n {
            guard offset<last else{return nil}
            let k=Int(bytes[offset]);offset+=1
            guard (2...96).contains(k),offset+8*k<=last else{return nil}
            var points=[SIMD2<Float>]()
            for _ in 0..<k {
                let x=coordinate(offset),y=coordinate(offset+4);offset+=8
                guard x>=(-512),y>=(-512),x<=1536,y<=1536 else{return nil}
                points.append(SIMD2(x,y))
            }
            result.append(points)
        }
        return offset==last ? result:nil
    }
}
