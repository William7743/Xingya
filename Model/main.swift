import Cocoa
import simd

typealias Vec=SIMD3<Float>
typealias UV=SIMD2<Float>
typealias Influences=[(Int,Float)]
let pi=Float.pi
func clamp(_ x:Float,_ l:Float=0,_ h:Float=1)->Float {max(l,min(h,x))}
func smooth(_ x:Float)->Float {let f=clamp(x);return f*f*(3-2*f)}
func sat(_ x:Float,_ center:Float,_ width:Float)->Float {smooth((x-center+width)/(2*width))}
func bell(_ x:Float,_ c:Float,_ w:Float)->Float{let f=(x-c)/w;return exp(-f*f)}
func mix(_ x:Vec,_ y:Vec,_ f:Float)->Vec{x+(y-x)*f}
func mix(_ x:Float,_ y:Float,_ f:Float)->Float{x+(y-x)*f}
let map=BodyMap()
let path=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Skin")
let color=CGColorSpace(name:CGColorSpace.sRGB)!
let format=CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
final class Reference {
    let w:Int,h:Int,context:CGContext,data:UnsafeMutablePointer<UInt8>
    init(_ name:String){
        let image=CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(path.appendingPathComponent(name+".png") as CFURL,nil)!,0,nil)!
        w=image.width;h=image.height
        context=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:color,bitmapInfo:format)!
        context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        data=context.data!.assumingMemoryBound(to:UInt8.self)
    }
    @inline(__always) func at(_ x:Int,_ y:Int)->Vec {
        let ix=(max(0,min(h-1,y))*w+max(0,min(w-1,x)))*4
        let a=Float(data[ix+3])
        if a<80 {return .zero}
        return Vec(Float(data[ix]),Float(data[ix+1]),Float(data[ix+2]))*(255/a)
    }
    @inline(__always) func sample(_ px:Float,_ py:Float)->Vec{
        let x=Int(px),y=Int(py)
        let a=at(x,y),b=at(x+1,y),c=at(x,y+1),d=at(x+1,y+1)
        if a != .zero && b != .zero && c != .zero && d != .zero{
            return mix(mix(a,b,px-Float(x)),mix(c,d,px-Float(x)),py-Float(y))
        }
        if a != .zero{return a}
        for delta in [1,2,4,7,11,17,25,34,47,65,84] {
            let s=px>443 ? -delta:delta
            let q=at(x+s,y);if q != .zero{return q}
            let r=at(x-s,y);if r != .zero{return r}
            let t=at(x,y+delta);if t != .zero{return t}
            let u=at(x,y-delta);if u != .zero{return u}
        }
        return Vec(47,43,52)
    }
}
let front=Reference("Front"),back=Reference("Back"),profile=Reference("Side")
struct Section {
    var y:Float,center:Float,r:Float,z:Float,d:Float
    init(_ y:Float,_ center:Float,_ r:Float,_ z:Float,_ d:Float){self.y=y;self.center=center;self.r=r;self.z=z;self.d=d}
    func lerp(to b:Section,_ f:Float)->Section{
        Section(mix(y,b.y,f),mix(center,b.center,f),mix(r,b.r,f),mix(z,b.z,f),mix(d,b.d,f))
    }
}
typealias Row=(Float,Float,Float,Float,Float)
struct Surface {
    var pos:Vec // millimetres: right, down, towards viewer
    var lipSide:Float=0 // duplicated mouth seam: -1 upper, +1 lower
    let section:Section,sn:Float,cs:Float,theta:Float
    var x:Float {pos.x}
    var y:Float {pos.y}
    var z:Float {pos.z}
}
struct SkinVertex {
    var pos:Vec,norm:Vec,uv:UV,indices:SIMD4<UInt16>,weights:SIMD4<Float>
}
let atlasW=4096,atlasH=3072
let atlas=CGContext(data:nil,width:atlasW,height:atlasH,bitsPerComponent:8,bytesPerRow:atlasW*4,space:color,bitmapInfo:format)!
let pixels=atlas.data!.assumingMemoryBound(to:UInt8.self)
var verts=[SkinVertex](),faces=[UInt32]()
var ox=6,oy=6,rowH=0
func chain(_ k:String)->Influences {[(map[k],1)]}
func ramp(_ a:String,_ b:String,_ fraction:Float)->Influences{
    if fraction<0.0001{return chain(a)}
    if fraction>0.9999{return chain(b)}
    return [(map[a],1-fraction),(map[b],fraction)]
}
func spine(_ y:Float)->Influences {
    let h=BodyMap.spineHeights,s=BodyMap.spineNames
    if y>=735{return chain("pelvis")}
    if y>=h[0] {return ramp("pelvis",s[0],(735-y)/(735-h[0]))}
    for i in 1..<h.count where y>=h[i] {return ramp(s[i-1],s[i],(h[i-1]-y)/(h[i-1]-h[i]))}
    return chain("C1")
}
func loft(_ name:String,_ rows:[Row],_ w:Int,_ h:Int,_ nx:Int,_ ny:Int,warp:(inout Surface)->Void={_ in},paint:(Surface)->Vec,weights:(Surface)->Influences) {
    let shape=rows.map{Section($0.0,$0.1,$0.2,$0.3,$0.4)}
    if ox+w+8>atlasW{oy+=rowH+12;ox=6;rowH=0}
    precondition(oy+h+8<atlasH,name+" atlas overflow");rowH=max(rowH,h)
    let x0=ox,y0=oy;ox+=w+12
    let top=shape.first!.y,bottom=shape.last!.y
    func row(_ v:Float)->Section{
        let y=mix(top,bottom,v)
        for j in 1..<shape.count where y<=shape[j].y {
            let a=shape[j-1],b=shape[j],t=(y-a.y)/(b.y-a.y)
            guard name == "head" || name == "neck" || name.hasSuffix("pony") else {return a.lerp(to:b,t)}
            // Monotone cubic cross-sections keep hair/skull normals continuous
            // without rounding intentional garment folds or overshooting rows.
            let previous=shape[max(0,j-2)],next=shape[min(shape.count-1,j+1)]
            func curve(_ av:Float,_ bv:Float,_ pv:Float,_ nv:Float)->Float {
                let step=b.y-a.y,delta=(bv-av)/step
                let left=(av-pv)/max(0.001,a.y-previous.y)
                let right=(nv-bv)/max(0.001,next.y-b.y)
                func slope(_ u:Float,_ v:Float)->Float {
                    u*v>0 ? 2*u*v/(u+v):0
                }
                let m0=j==1 ? delta:slope(left,delta)
                let m1=j==shape.count-1 ? delta:slope(delta,right)
                let t2=t*t,t3=t2*t
                return (2*t3-3*t2+1)*av+(t3-2*t2+t)*step*m0+(-2*t3+3*t2)*bv+(t3-t2)*step*m1
            }
            return Section(y,curve(a.center,b.center,previous.center,next.center),
                           curve(a.r,b.r,previous.r,next.r),curve(a.z,b.z,previous.z,next.z),
                           curve(a.d,b.d,previous.d,next.d))
        }
        return shape.last!
    }
    func point(_ r:Section,_ u:Float)->Surface {
        let a=(u-0.5)*2*pi,s=sin(a),c=cos(a)
        var r=r
        if name == "head" {
            let x=abs(r.center+s*r.r)
            let mouthLine:Float=209-2*pow(min(x/24,1),2)
            let mask=bell(r.y,208.5,5)*(1-smooth((x-24)/4))*smooth((c-0.7)/0.2)
            let y=r.y+(mouthLine-208.5)*mask
            r=row((y-top)/(bottom-top))
        }
        var p=Surface(pos:Vec(r.center+s*r.r,r.y,r.z+c*r.d),section:r,sn:s,cs:c,theta:a)
        warp(&p);return p
    }
    // The atlas is generated by projecting front, side and back views onto the
    // actual 3D surface. Vertices on either side of the seam coincide.
    for iy in -4..<(h+4){
        let r=row(clamp(Float(iy)/Float(h-1)))
        for ix in -4..<(w+4){
            let u=Float(ix)/Float(w-1)
            let q=paint(point(r,u))
            let offset=((y0+iy)*atlasW+x0+ix)*4
            pixels[offset]=UInt8(clamp(q.x+0.5,0,255));pixels[offset+1]=UInt8(clamp(q.y+0.5,0,255))
            pixels[offset+2]=UInt8(clamp(q.z+0.5,0,255));pixels[offset+3]=255
        }
    }
    let base=verts.count
    var ys=(0...ny).map{Float($0)/Float(ny)}
    for r in shape[1..<(shape.count-1)] {
        let n=(r.y-top)/(bottom-top)
        if !ys.contains(where:{abs($0-n)<0.001}) {ys.append(n)}
    }
    if name == "head" {
        let seam:Float=(208.5-top)/(bottom-top)
        ys.removeAll{abs($0-seam)<0.0001}
        ys += [seam,seam]
    }
    ys.sort()
    for (iy,v) in ys.enumerated(){
        let r=row(v)
        for ix in 0...nx {
            let u=Float(ix)/Float(nx)
            var p=point(r,u)
            if name == "head" && abs(r.y-208.5)<0.001 {
                p.lipSide=(iy>0 && abs(ys[iy-1]-v)<0.0001) ? 1:-1
            }
            let uv=UV((Float(x0)+0.5+u*Float(w-1))/Float(atlasW),(Float(y0)+0.5+v*Float(h-1))/Float(atlasH))
            let tx=point(r,u+0.0006).pos-point(r,u-0.0006).pos
            let ty=point(row(clamp(v+0.0045)),u).pos-point(row(clamp(v-0.0045)),u).pos
            var norm=simd_normalize(simd_cross(tx,ty))*Vec(1,-1,1)
            if !norm.x.isFinite{norm=Vec(p.sn,0,p.cs)}
            let influence=weights(p)
            var i=SIMD4<UInt16>(repeating:0),amt=SIMD4<Float>.zero
            precondition(influence.count<=4)
            for (k,pair) in influence.enumerated(){i[k]=UInt16(pair.0);amt[k]=clamp(pair.1)}
            let sum=amt.x+amt.y+amt.z+amt.w
            precondition(sum>0.001 && p.pos.x.isFinite)
            let pos=Vec(p.pos.x,1766-p.pos.y,p.pos.z)*0.001
            verts.append(SkinVertex(pos:pos,norm:norm,uv:uv,indices:i,weights:amt/sum))
            if ix>0 && iy>0 && abs(v-ys[iy-1])>0.00001 {
                let d=UInt32(base+iy*(nx+1)+ix),c=d-1,b=d-UInt32(nx+1),a=b-1
                faces.append(contentsOf:[a,c,b,b,c,d])
            }
        }
    }
    print(name,"at",x0,y0,w,h,"mesh",nx,ys.count)
}
func project(_ p:Surface,_ fx:Float?=nil,_ fy:Float?=nil,_ bx:Float?=nil,_ by:Float?=nil)->Vec{
    let x=fx ?? p.x,y=fy ?? p.y
    if p.cs>0.30 {return front.sample(443.5+x,y)}
    if p.cs < -0.30 {return back.sample(443.5-(bx ?? x),by ?? y)}
    return mix(back.sample(443.5-(bx ?? x),by ?? y),front.sample(443.5+x,y),sat(p.cs,0,0.3))
}
func sideColor(_ base:Vec,_ p:Surface,_ origin:Float,_ lo:Float=0.63,_ v:Float?=nil)->Vec{
    let amt=1-smooth(abs(p.cs)/lo)
    if amt<0.0001{return base}
    return mix(base,profile.sample(origin+p.z,v ?? p.y),amt)
}

// Head. The cross sections follow the profile from the crown to the chin.
// The forward surface has separate cheek, orbital, bridge, lip and brow relief.
let skull:[Row]=[
    (10,0,2,-12,3),(13,0,33,-7,39),(24,0,61,-6,70),(42,0,78,-7,91),
    (67,0,90,-3,105),(90,0,93,-2,111),(114,0,93,0,110),
    (130,0,91,-4,107),(140,0,87,-3,101),(151,0,83,-2,100),
    (164,0,79.4,1,99),(180,0,71.8,5,95),(192,0,64.1,9,91),
    (203,0,56.5,19,80),(214,0,48.1,35,62),(224,0,38,52,44),
    (232,0,27,67,28),(238,0,16.5,76,17),(241.2,0,7.5,82,8),(242,0,0.9,83.2,0.9)]
loft("head",skull,1024,502,172,156,warp:{p in
    // Lift the underside of the ramus before it reaches the neck.
    // The mouth seam, the tip of the chin and both eyes stay in bind space.
    let lift=smooth((p.y-181)/42)*smooth((83-p.z)/76)
    p.pos.y-=5.6*lift
    if p.cs>0 {
        let x=abs(p.x),y=p.y
        let bridge=bell(x,0,9.6)*(bell(y,172,26)*15+bell(y,185,6.2)*7.2)
        let wings=bell(x,9,5)*bell(y,189,4.6)*6.4
        let brow=bell(x,34,23)*bell(y,134,10)*4.7
        let orbit=bell(x,31,17)*bell(y,151,9.4)*6.5
        let cheeks=bell(x,40,25)*bell(y,172,18)*5.9
        let lips=bell(x,0,19)*(bell(y,205,3)*5+bell(y,213,4)*5.1)
        let temples=bell(x,64,14)*bell(y,148,26)*2.7
        p.pos.z+=(bridge+wings+brow-orbit+cheeks+lips-temples)*smooth(p.cs*2)
        // Fuller front plane at the temples reduces texture stretching in profile.
        p.pos.z+=smooth((x-8)/52)*p.cs*10*bell(y,144,64)
    }
},paint:{p in
    // Elliptic rings have a different silhouette from the painted front.
    // A camera-space contour is not a skin feature. Map into the interior
    // of the cheek before the source projection crosses the jaw contour.
    let x=abs(p.x)
    let cheek=smooth((p.y-198)/21)*smooth((x-13)/15)
    let lower=smooth((p.y-219)/17)
    let u=p.x*(1-0.16*cheek-0.035*lower)
    let margin=4.5+2.8*smooth(x/28)
    let high=242.2-0.0145*u*u-0.117*abs(u)-margin
    // Soft minimum makes the view transition differentiable. Avoid the
    // source's lip corners on the lateral plane.
    let v=p.y-(p.y-high+sqrt((p.y-high)*(p.y-high)+9))*0.5
    let frontY=mix(p.y,v,max(cheek,lower))
    let f=project(p,u,frontY,p.x*0.97,max(13,p.y*0.96))
    // Head-only projection confidence: strongly foreshortened front texels are
    // replaced by the matching profile reference before reaching the silhouette.
    let frontWeight=pow(abs(p.cs),8)
    let sideWeight=pow(abs(p.sn),8)
    // The front view supplies both eyes. The single profile eye must not be
    // projected over the front-view outer eyelash a second time.
    let eyeProtect=(1-smooth((abs(p.x)-55)/20))*(1-smooth((abs(p.y-151)-11)/12))*smooth(p.cs*3)
    let sideConfidence=sideWeight/max(0.0001,frontWeight+sideWeight)
    let originalBlend=1-smooth(abs(p.cs)/(p.y>134 ? 0.64:0.69))
    let blend=mix(originalBlend,sideConfidence,smooth((p.y-125)/28)*(1-eyeProtect))
    let q=mix(f,profile.sample(419+p.z,p.y),blend)
    // At the bottom of a horizontal ring the back-view projection
    // would pick up hair, even though that surface is under the chin.
    let under=smooth((p.y-210)/30)*(1-0.74*smooth((p.cs+0.03)/0.9))
    let throat=smooth((p.y-208)/23)*smooth((p.z-22)/41)*(1-smooth((p.cs+0.32)/0.74))
    let submental=mix(Vec(157,117,115),Vec(205,163,159),smooth((p.z-37)/45))
    return mix(q,submental,throat)*(1-0.12*under)
},weights:{p in
    guard p.cs>0.34 || p.y>217 else{return chain("head")}
    let x=abs(p.x),y=p.y,pref=p.x<0 ? "R.":"L."
    let eyeX=31.3+0.19*(y-151)
    let dx=x-eyeX
    let center=151.8-dx*0.10
    if abs(dx)<25 && abs(y-center)<20 {
        let fx=1-smooth((abs(dx)-11)/11)
        let v=abs(y-center)
        let eye=fx*(1-smooth((v-4)/6))
        // Keep the eyebrow outside the eyelid skinning support.
        let brow=fx*(1-smooth((v-7)/6))
        if y<center{return ramp("head",pref+"lid",brow)}
        return ramp("head",pref+"eye",eye)
    }
    let smile=bell(x,19,9)*bell(y,209,6)
    // The small chin cap moves with the mandible on every side. A hemisphere
    // cutoff at the cap otherwise folds it into a pointed flap in profile.
    var jaw=sat(y,214,6)*mix(smooth((p.cs-0.34)*3),1,sat(y,226,9))
    let mouthLine:Float=209-2*pow(min(x/24,1),2)
    let opening=(1-smooth(x/24))*smooth((p.cs-0.7)/0.2)
    if p.lipSide<0 {jaw *= 1-opening}
    else if p.lipSide>0 || y>mouthLine {jaw=max(jaw,min(1,opening/max(0.001,1-smile)))}
    return [(map["head"],(1-jaw)*(1-smile)),(map["jaw"],jaw*(1-smile)),(map[pref+"lip"],smile)]
})
let body:[Row]=[
    (245,0,42,-5,52),(250,0,92,-15,69),(255,0,111,-18,77),
    (271,0,128,-22,89),(295,0,146,-23,97),(312,0,164,-19,103),
    (331,0,183,-15,112),(343,0,186,-14,116),(357,0,167,-10,119),
    (375,0,153,-2,124),(402,0,149,6,131),(435,0,147,15,139),
    (456,0,147,17,136),(487,0,146,9,126),(512,0,146,3,119),
    (532,0,145,1,118),(553,0,138,-3,112),(562,0,128,-4,108),
    (584,0,129,-4,107),(598,0,132,-4,107),(603,0,124,-2,102),
    (610,0,110,0,99),(625,0,115,2,101),(646,0,123,2,105),
    (656,0,125,2,103),(670,0,112,2,94)]
loft("torso",body,1250,616,94,78,warp:{p in
    if p.cs>0 {
        let x=abs(p.x),y=p.y
        p.pos.z+=bell(y,449,61)*(12*bell(x,54,34)-16*bell(x,0,25))*p.cs
        p.pos.z+=5*bell(x,76,10)*bell(y,480,140)
        p.pos.z-=3*bell(x,0,4)*bell(y,625,6)
        p.pos.z+=1.8*bell(y,555,59)*sin(p.x*0.103+p.y*0.067)
    }else{p.pos.z-=14*bell(p.y,334,53)*bell(p.x,0,110)}
},paint:{p in
    var x=p.x
    if p.y<314 {x=clamp(x,-p.section.r+4,p.section.r-4)}
    let b=project(p,x,p.y,clamp(p.x,-131,131),p.y)
    if abs(p.cs)<0.52 && p.y<600 {
        // The side reference includes an arm, so use its exposed jacket panel.
        let r=profile.sample(clamp(432+p.z,455,510),p.y+1.2)
        return mix(b,r,(1-smooth(abs(p.cs)/0.52))*0.72)
    }
    return b
},weights:{p in
    let pref=p.x<0 ? "R.":"L."
    let f=sat(abs(p.x),126,32)*(1-sat(p.y,391,50))
    if f<0.005{return spine(p.y)}
    return spine(p.y).map{($0.0,$0.1*(1-f))}+[(map[pref+"scapula"],f)]
})
let belt:[Row]=[(629,0,119,-5,94),(636,0,128,-4,108),(654,0,137,0,114),
(672,0,142,1,118),(680,0,143,1,118),(685,0,142,-2,114),
(710,0,154,-5,119),(727,0,163,-6,121),(752,0,174,-8,126),
(775,0,182,-10,125),(792,0,189,-13,118),(806,0,177,-15,112),
(823,0,130,-18,90),(833,0,62,-14,56),(837,0,1,-14,4)]
loft("pelvis",belt,1088,262,96,50,warp:{p in
    let a=sat(p.y,750,58)
    p.pos.z-=a*bell(p.x,0,38)*p.cs*28
    p.pos.z+=bell(p.y,670,20)*bell(p.x,0,38)*8
},paint:{p in
    sideColor(project(p,p.x*0.986,p.y),p,437,0.48)
},weights:{p in
    let f=sat(p.y,783,55)*sat(abs(p.x),55,47)*0.48
    if f<0.001{return spine(p.y)}
    return ramp("pelvis",p.x<0 ? "R.hip":"L.hip",f)
})
loft("neck",[(159,0,34,13,36),(195,0,39,3,45),(222,0,38,-1,45),(237,0,40,-2,47),(248,0,44,0,50),(257,0,50,0,52),(292,0,55,0,55),(314,0,64,0,60)],405,191,58,29,warp:{p in
    let side=abs(p.sn)
    let stem=0.37+0.46*smooth((265-p.y)/59)
    let relief=bell(side,stem,0.16)*smooth((p.cs+0.33)/0.77)
    p.pos.z+=1.3*relief+0.9*bell(side,0,0.25)*p.cs
    p.pos.x+=p.sn*1.1*relief
},paint:{p in
    // The old neck sampled a second face. Keep the throat in shadow
    // and wrap the actual standing collar around it, including in profile.
    let s=smooth((p.cs+0.92)/1.88)
    let stem=0.37+0.46*smooth((265-p.y)/59),side=abs(p.sn)
    let tendon=(bell(side,stem,0.17)-0.79*bell(side,stem-0.17,0.14))*s
    let occ=smooth((p.y-197-20*s+4*p.sn)/31)
    let neck=mix(Vec(119,85,87),Vec(207,167,158),s)
    let light=0.05*bell(p.sn,-0.8,0.26)+0.036*bell(side,1,0.09)
    let shade=0.57+0.32*occ+0.053*tendon+light
    let lip=p.y-240+5*(1-p.cs)
    let collar=project(p,p.x*0.95,max(251,p.y))
    let collarEdge=mix(Vec(58,46,55),collar,smooth((lip-2)/5))
    return mix(neck*(shade-0.145*bell(lip,0,3.7)),collarEdge,smooth(lip/2.4))
},weights:{p in p.y<214 ? chain("head"):spine(p.y)})
for (sideIndex,pref) in BodyMap.prefixes.enumerated(){
    let s:Float=sideIndex==0 ? -1:1
    let sleeve:[Row]=[
        (307,142,1,-7,5),(316,152,31,-7,45),(330,157,46,-6,66),(342,159,54,-5,78),
        (348,159,54,-5,79),(353,157,45,-4,68),(371,161,49,-3,70),
        (400,171,50,-2,69),(427,181,53,-2,67),(448,189,56,-2,66),
        (463,193,56,-1,66),(483,197,54,0,67),(509,201,54,1,65),
        (520,209,57,2,67),(536,214,58,3,64),(552,219,59,4,64),(565,222,64,5,69),
        (576,222,56,5,60),(597,228,55,6,64),(615,233,69,7,75),
        (635,239,70,8,74),(645,245,61,10,66),(659,251,64,10,75),
        (674,259,59,11,66),(686,266,49,12,58),(696,271,38,13,48),
        (705,273,34,13,40),(718,279,35,13,41),(731,283,31,13,36),
        (737,285,27,13,31),(760,295,25,13,28),(775,300,30,14,30),(795,306,31,14,30),(805,307,26,14,24)]
    loft(pref+"arm",sleeve.map{($0.0,$0.1*s,$0.2,$0.3,$0.4)},560,598,50,78,warp:{p in
        let thick=bell(p.y,625,99)
        p.pos.z+=2.4*sin(p.theta*4+p.y*0.064)*thick
        p.pos.y+=p.sn*s*12*sat(p.y,674,40)
    },paint:{p in
        let out=p.sn*s
        let a=p.section
        let xtex=a.center+s*out*(a.r*0.88)
        let y=p.y
        let q=front.sample(443.5+xtex,y)
        let backX=abs(xtex)
        let f=back.sample(443.5-s*backX,y)
        let noHair=sat(y,600,26)
        var c=mix(mix(q,f,noHair),q,sat(p.cs,0,0.3))
        if y<600 && out>0.25 && y>349 {
            let sleeveZ=380+p.z+24*bell(y,410,110)
            let v=profile.sample(clamp(sleeveZ,336,431),y)
            c=mix(c,v,sat(out,0.80,0.19)*0.88)
        }
        if out < -0.77 && y<671 {c=mix(c,Vec(39,35,43),smooth((-out-0.77)/0.20)*0.68)}
        return c
    },weights:{p in
        let y=p.section.y
        if y<392{return ramp(pref+"scapula",pref+"shoulder",sat(y,342,48))}
        if y<625{return ramp(pref+"shoulder",pref+"elbow",sat(y,565,53))}
        if y<770{return ramp(pref+"elbow",pref+"radius",sat(y,691,65))}
        return ramp(pref+"radius",pref+"wrist",sat(y,793,17))
    })
    let leg:[Row]=[
        (682,83,42,-12,58),(698,86,64,-13,85),(724,87,78,-14,104),
        (753,89,85,-13,114),(778,93,91,-12,122),(797,97,96,-11,123),
        (815,99,98,-10,119),(835,104,99,-8,115),(861,108,98,-4,111),
        (879,110,94,-2,107),(895,110,90,0,103),(908,110,92,2,102),
        (934,109,89,5,98),(940,108,82,6,94),(945,106,77,6,87),
        (974,107,72,9,83),(1015,111,68,14,75),(1062,113,62,18,69),
        (1102,115,57,21,64),(1134,118,55,23,60),(1151,121,55,21,59),
        (1172,125,53,18,55),(1191,130,52,14,55),(1218,136,55,5,58),
        (1253,141,60,-2,61),(1285,143,62,-7,63),(1321,145,59,-10,63),
        (1364,148,53,-11,58),(1403,151,45,-12,51),(1435,151,40,-11,47),
        (1445,151,37,-9,40)]
    loft(pref+"leg",leg.map{($0.0,$0.1*s,$0.2,$0.3,$0.4)},680,860,64,89,warp:{p in
        let out=p.sn*s
        if out>0 {p.pos.x+=s*bell(p.y,837,45)*out*5}
        p.pos.z+=bell(p.y,1149,37)*bell(p.cs,1,0.39)*7
        if p.y>875 && p.y<951{p.pos.y-=4*out}
    },paint:{p in
        let x=p.section.center+(p.x-p.section.center)*(p.y>938 ? 0.95:0.965)
        let q=project(p,x,p.y,x*0.985,p.y)
        if p.y<933 {return sideColor(q,p,442,0.59,p.y+3)}
        if p.y<946 || p.y>1412{return q}
        let origin:Float=419-6*bell(p.y,1300,98)
        return sideColor(q,p,origin,0.61,p.y)
    },weights:{p in
        if p.y<875{return ramp("pelvis",pref+"hip",sat(p.y,771,79))}
        return ramp(pref+"hip",pref+"knee",sat(p.y,1146,67))
    })
}
for (sideIndex,pref) in BodyMap.prefixes.enumerated(){
    let s:Float=sideIndex==0 ? -1:1
    let boot:[Row]=[
        (1411,150,43,-10,46),(1418,150,54,-8,57),(1425,150,55,-7,59),
        (1435,150,52,-6,56),(1453,150,51,-6,57),(1465,150,55,-5,61),
        (1474,150,58,-4,63),(1493,150,56,-3,62),(1497,150,49,-3,56),
        (1521,150,47,-3,54),(1525,150,53,-3,60),(1542,150,53,-3,60),
        (1549,150,46,-2,54),(1570,150,45,-1,55),(1591,150,47,1,59),
        (1607,150,48,3,64),(1629,150,51,9,73),(1643,150,54,17,82),
        (1655,150,54,28,94),(1664,150,55,43,109),(1673,150,55,58,125),
        (1685,150,57,65,131),(1697,150,58,66,134),(1706,150,60,65,134),
        (1713,150,64,65,137),(1718,150,66,65,138),(1726,150,66,65,138),
        (1742,150,66,65,138),(1759,150,67,65,138),(1763,150,64,65,134),
        (1764,150,46,65,90),(1766,150,2,65,3)]
    loft(pref+"boot",boot.map{($0.0,$0.1*s,$0.2,$0.3,$0.4)},698,425,64,65,warp:{p in
        let a=sat(p.section.y,1660,45)
        let r=p.section
        let sz:Float=p.sn<0 ? -1:1
        let cz:Float=p.cs<0 ? -1:1
        p.pos.x=r.center+mix(p.sn,sz*pow(abs(p.sn),0.67),a)*r.r
        p.pos.z=r.z+mix(p.cs,cz*pow(abs(p.cs),0.79),a)*r.d
        let b=bell(p.z,38,55)*sat(p.y,1738,23)
        p.pos.y-=b*12
        if p.y>1748 {p.pos.y-=5*bell(sin(p.z*0.19),0,0.29)}
    },paint:{p in
        let x=p.section.center+(p.x-p.section.center)*0.905
        let yy=clamp(p.section.y,1421,1759)
        if p.section.y>1760{return Vec(31,29,35)}
        let base=project(p,x,yy,x,clamp(yy-4,1420,1756))
        let c=sideColor(base,p,402,0.84,min(1752,yy+2))
        return c
    },weights:{p in
        let y=p.section.y
        if y<1640{return ramp(pref+"knee",pref+"ankle",sat(y,1605,47))}
        let f=sat(p.z,125,39)*sat(y,1681,25)
        if f<0.001{return ramp(pref+"ankle",pref+"subtalar",sat(y,1655,25))}
        let x=s*p.x-150
        var k=0
        for j in 1..<5 where abs(BodyMap.footX[j]-x)<abs(BodyMap.footX[k]-x){k=j}
        let d=BodyMap.toeCount(k)
        let a=clamp((p.z-112)/BodyMap.toeLength[k])*Float(d-1)
        let part=min(d-1,Int(a)),next=min(d-1,part+1)
        let name=pref+BodyMap.toeNames[k]+"."
        var q=ramp(name+String(part+1),name+String(next+1),a-Float(part))
        q=q.map{($0.0,$0.1*f)};q.append((map[pref+"subtalar"],1-f))
        return q
    })
    let tail:[Row]=[(4,90,2,-61,6),(12,91,19,-68,19),(27,93,33,-75,33),
        (49,106,38,-81,40),(73,112,39,-90,43),(109,116,39,-99,44),
        (151,121,40,-107,42),(190,127,41,-116,45),(239,136,44,-133,43),
        (280,144,43,-149,41),(324,153,40,-164,44),(372,158,38,-174,40),
        (427,163,36,-193,39),(480,166,33,-210,34),(535,165,25,-216,33),
        (567,164,17,-217,23),(590,161,8,-216,11),(611,157,1,-216,3)]
    loft(pref+"pony",tail.map{($0.0,$0.1*s,$0.2,$0.3,$0.4)},414,680,45,72,warp:{p in
        let wave=0.034*sin(p.theta*9+p.y*0.028)+0.020*cos(p.theta*12-p.y*0.019)
        p.pos.x+=p.sn*p.section.r*wave+2*sin(p.y*0.037+s)
        p.pos.z+=p.cs*p.section.d*wave+3*cos(p.y*0.041+s)
        p.pos.y+=sat(p.y,490,55)*(19*sin(3*p.theta)-9*cos(6*p.theta))
    },paint:{p in
        let a=p.section,tex=min(571,max(14,p.y*0.967))
        let tx=a.center+0.77*a.r*p.sn
        let scol=profile.sample(309+(p.z-a.z)*0.75-0.11*tex,tex)
        let bcol=back.sample(443.5-tx,tex)
        let q=mix(scol,bcol,0.68)
        let hairOK=q.x>q.y*1.13 && q.x>65
        let f=hairOK ? q:scol
        return f*(0.90+0.08*abs(p.cs)+0.06*sin(p.theta*31+p.y*0.019))
    },weights:{p in
        let q=clamp((p.y-34)/94,0,5)
        let k=Int(q),a=pref+"tail"
        return ramp(a+String(k),a+String(min(k+1,5)),q-Float(k))
    })
}
var data=Data()
func add<T>(_ t:T){var value=t;withUnsafeBytes(of:&value){data.append(contentsOf:$0)}}
func array<T>(_ a:[T]){a.withUnsafeBytes{data.append(contentsOf:$0)}}
add(UInt32(783206));add(UInt32(verts.count));add(UInt32(faces.count));add(UInt32(map.bones.count))
array(verts.map{$0.pos});array(verts.map{$0.norm});array(verts.map{$0.uv})
array(verts.map{$0.indices});array(verts.map{$0.weights});array(faces)
try! data.write(to:path.appendingPathComponent("Xingya.skin"),options:.atomic)
let dest=CGImageDestinationCreateWithURL(path.appendingPathComponent("Surface.png") as CFURL,"public.png" as CFString,1,nil)!
CGImageDestinationAddImage(dest,atlas.makeImage()!,nil);precondition(CGImageDestinationFinalize(dest))
print("mesh",verts.count,faces.count/3,"bones",map.bones.count,"binary",data.count)
