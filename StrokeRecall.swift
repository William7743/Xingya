import Foundation
import simd

/// A conservative candidate for one previously and explicitly learned single
/// stroke. Coordinates remain in the board's x-right/y-up frame. There is no
/// rotation, reflection, reversal, action execution or learning in this API.
enum StrokeRecall {
    struct Match {
        let index: Int
        /// Estimated position on the learned stroke, by arc length (0...1).
        let fraction: Float
        /// Heuristic combined geometric fit and separation from the runner-up.
        /// This is a selective match score, not a calibrated probability.
        let confidence: Float
    }

    static func identify(_ prefix: [SIMD2<Float>], among: [[SIMD2<Float>]]) -> Match? {
        guard (1...6).contains(among.count),
              let observed = Path(prefix, limit: 900), observed.length >= 0.135,
              observed.originalDistinct >= 4,
              among.allSatisfy({ (2...900).contains($0.count) }) else { return nil }
        // Invalid templates are not silently omitted: an omitted competitor
        // could otherwise turn an ambiguous match into a confident one.
        var learned: [Path] = []
        for stroke in among {
            guard let path = Path(stroke, limit: 900), path.length >= 0.13 else { return nil }
            learned.append(path)
        }

        let query = observed.uniform(33)
        let queryDirections = directions(query)
        guard queryDirections.count == query.count - 1 else { return nil }
        let ranked = learned.enumerated().compactMap { index, path in
            bestFit(path: path, query: query, queryDirections: queryDirections,
                    observedLength: observed.length, index: index)
        }.sorted { $0.cost < $1.cost }
        guard let best = ranked.first, best.eligible,
              best.fraction >= 0.25, best.fraction <= 1 else { return nil }

        let single = learned.count == 1
        // With one exemplar there is no competing label to support the
        // distinction, so require more of the actual stroke and a tighter fit.
        let fitLimit: Float = single ? 0.60 : 0.78
        guard best.cost <= fitLimit else { return nil }
        if single && (best.fraction < 0.36 || observed.length < 0.17) { return nil }

        let separation: Float
        if let challenger = ranked.dropFirst().first {
            separation = challenger.cost - best.cost
            // A challenger outside the acceptance ellipse still provides
            // evidence of ambiguity when its geometric cost is close.
            guard separation >= max(0.14, best.cost * 0.25) else { return nil }
        } else {
            separation = 0.40
        }
        let quality = max(0, min(1, 1 - best.cost / fitLimit))
        let distinction = min(1, separation / 0.48)
        let completeness = min(1, max(0, (best.fraction - 0.25) / 0.42))
        let confidence = min(0.99, 0.52 + 0.28 * quality + 0.13 * distinction + 0.06 * completeness)
        guard confidence >= (single ? 0.79 : 0.80) else { return nil }
        return Match(index: best.index, fraction: best.fraction, confidence: confidence)
    }

    private struct Fit {
        let index: Int
        let fraction: Float
        let cost: Float
        let eligible: Bool
    }

    private static func bestFit(path: Path, query: [SIMD2<Float>],
                                queryDirections: [SIMD2<Float>], observedLength: Float, index: Int) -> Fit? {
        let approximate = observedLength / path.length
        // Search a plausible fraction range instead of assuming the user and
        // learned trace have the same physical size or frame count.
        // Even an incomplete opening of a much longer learned stroke is
        // a challenger; minimum completion applies only to the winning label.
        let lo = max(0.035, approximate / 1.32)
        let hi = min(1, approximate / 0.73)
        guard lo <= hi else { return nil }
        let steps = max(2, Int(ceil((hi-lo)*100)))
        var best: Fit?
        for step in 0...steps {
            let fraction = lo + (hi-lo)*Float(step)/Float(steps)
            let template = path.uniform(query.count, fraction: fraction)
            guard let candidate = compare(template: template, query: query, queryDirections: queryDirections,
                                          templateLength: path.length*fraction, observedLength: observedLength,
                                          index: index, fraction: fraction) else { continue }
            if let previous=best {
                if candidate.cost<previous.cost {best=candidate}
            } else {best=candidate}
        }
        // Locally refine arc fraction without changing the matching method.
        if let coarse=best {
            for offset:Float in [-0.006,-0.003,0.003,0.006] {
                let f=max(lo,min(hi,coarse.fraction+offset))
                let t=path.uniform(query.count,fraction:f)
                if let refined=compare(template:t,query:query,queryDirections:queryDirections,
                                       templateLength:path.length*f,observedLength:observedLength,index:index,fraction:f),
                   refined.cost<best!.cost {best=refined}
            }
        }
        return best
    }

    private static func compare(template: [SIMD2<Float>], query: [SIMD2<Float>],
                                queryDirections: [SIMD2<Float>], templateLength: Float, observedLength: Float,
                                index: Int, fraction: Float) -> Fit? {
        let n=Float(query.count)
        let mt=template.reduce(.zero,+)/n,mq=query.reduce(.zero,+)/n
        var variance:Float=0,covariance:Float=0
        for (t,q) in zip(template,query) {
            let a=t-mt,b=q-mq
            variance+=simd_dot(a,a);covariance+=simd_dot(a,b)
        }
        guard variance>0.00001 else{return nil}
        let unconstrained=covariance/variance
        // The only fitted linear transform is a positive isotropic scale.
        // It cannot rotate, reflect or reverse a stroke.
        let scale=max(0.82,min(1.22,unconstrained))
        let offset=mq-mt*scale
        let transformedStart=template[0]*scale+offset
        let shift=simd_length(transformedStart-template[0])
        let startError=simd_length(transformedStart-query[0])
        let endError=simd_length(template.last!*scale+offset-query.last!)
        var squared:Float=0,maxResidual:Float=0
        for (t,q) in zip(template,query) {
            let error=simd_length(t*scale+offset-q)
            squared+=error*error;maxResidual=max(maxResidual,error)
        }
        let rms=sqrt(squared/n)
        let relativeArcError=abs(scale*templateLength-observedLength)/max(observedLength,0.08)
        let templateDirections=directions(template)
        guard templateDirections.count==queryDirections.count else{return nil}
        var tangentLoss:Float=0
        var backward=0
        for (a,b) in zip(templateDirections,queryDirections) {
            let dot=max(-1,min(1,simd_dot(a,b)))
            tangentLoss += 1-dot
            if dot < -0.12 {backward+=1}
        }
        tangentLoss /= Float(templateDirections.count)
        let wrongDirection=Float(backward)/Float(templateDirections.count)

        // Absolute error, endpoint shape, tangent and path length evidence.
        // The minor transform penalty regularizes scale/fraction ambiguity.
        let spatialTolerance:Float = 0.014+min(0.012,observedLength*0.022)
        let endpointTolerance:Float = 0.020+min(0.014,observedLength*0.025)
        let transformPenalty=0.075*abs(scale-1)/0.22+0.045*shift/0.095
        let cost = 0.53*rms/spatialTolerance + 0.20*sqrt(tangentLoss)/0.42
            + 0.14*max(startError,endError)/endpointTolerance + 0.08*relativeArcError/0.125
            + transformPenalty
        guard cost.isFinite else{return nil}
        let eligible = (unconstrained>=0.75 && unconstrained<=1.30 &&
                        shift<=0.095 && rms<=spatialTolerance &&
                        maxResidual<=max(0.036,spatialTolerance*1.8) &&
                        max(startError,endError)<=endpointTolerance*1.20 &&
                        tangentLoss<=0.165 && wrongDirection<=0.125 &&
                        relativeArcError<=0.155)
        return Fit(index:index,fraction:fraction,cost:cost,eligible:eligible)
    }

    private static func directions(_ points:[SIMD2<Float>])->[SIMD2<Float>] {
        var output:[SIMD2<Float>]=[]
        output.reserveCapacity(points.count-1)
        for i in 1..<points.count {
            let delta=points[i]-points[i-1],length=simd_length(delta)
            guard length>0.000001 else{return []}
            output.append(delta/length)
        }
        return output
    }

    private struct Path {
        let points:[SIMD2<Float>]
        let arc:[Float]
        let originalDistinct:Int
        var length:Float{arc.last!}

        init?(_ input:[SIMD2<Float>],limit:Int) {
            guard (2...limit).contains(input.count),
                  input.allSatisfy({$0.x.isFinite && $0.y.isFinite &&
                                    (0...1).contains($0.x) && (0...1).contains($0.y)}) else{return nil}
            var distinct:[SIMD2<Float>]=[]
            distinct.reserveCapacity(input.count)
            for p in input {
                if distinct.last.map({simd_length(p-$0)>0.0013}) ?? true{distinct.append(p)}
            }
            // Preserve the original terminal point when it is slightly closer
            // than the deduplication radius.
            if let last=input.last,let prior=distinct.last,simd_length(last-prior)>0.000001{distinct.append(last)}
            guard distinct.count>=2 else{return nil}
            originalDistinct=distinct.count

            // Remove sampling jitter on the scale of a few board pixels.
            // Douglas-Peucker preserves a turn when it departs from its chord.
            let simplified=Self.simplify(distinct,tolerance:0.0040)
            let rawArc=Self.arcLengths(simplified)
            guard let rawLength=rawArc.last,rawLength>=0.025,rawLength<=6 else{return nil}
            let intervals=max(4,min(600,Int(ceil(rawLength/0.009))))
            let sampled=Self.resample(simplified,arc:rawArc,count:intervals+1,distance:rawLength)
            var smooth=sampled
            if sampled.count>=5{
                for i in 1..<(sampled.count-1){smooth[i]=(sampled[i-1]+sampled[i]*2+sampled[i+1])*0.25}
            }
            var clean:[SIMD2<Float>]=[]
            for p in smooth where clean.last.map({simd_length(p-$0)>0.000001}) ?? true{clean.append(p)}
            guard clean.count>=2 else{return nil}
            let lengths=Self.arcLengths(clean)
            guard let length=lengths.last,length>=0.025,length.isFinite else{return nil}
            points=clean;arc=lengths
        }

        func uniform(_ count:Int,fraction:Float=1)->[SIMD2<Float>] {
            Self.resample(points,arc:arc,count:count,distance:length*fraction)
        }

        private static func arcLengths(_ points:[SIMD2<Float>])->[Float] {
            var result:[Float]=[0]
            result.reserveCapacity(points.count)
            for i in 1..<points.count{result.append(result.last!+simd_length(points[i]-points[i-1]))}
            return result
        }

        private static func resample(_ points:[SIMD2<Float>],arc:[Float],count:Int,distance:Float)->[SIMD2<Float>] {
            var output:[SIMD2<Float>]=[];output.reserveCapacity(count)
            var edge=1
            for i in 0..<count{
                let s=distance*Float(i)/Float(count-1)
                while edge<arc.count-1 && arc[edge]<s{edge+=1}
                let ds=arc[edge]-arc[edge-1]
                let u=ds>0.0000001 ? max(0,min(1,(s-arc[edge-1])/ds)):0
                output.append(points[edge-1]+(points[edge]-points[edge-1])*u)
            }
            return output
        }

        private static func simplify(_ points:[SIMD2<Float>],tolerance:Float)->[SIMD2<Float>] {
            var keep=[Bool](repeating:false,count:points.count)
            keep[0]=true;keep[points.count-1]=true
            var stack=[(0,points.count-1)]
            let threshold=tolerance*tolerance
            while let (a,b)=stack.popLast(){
                if b<=a+1{continue}
                let p=points[a],delta=points[b]-p
                let norm=simd_dot(delta,delta)
                var furthest=threshold,index:Int?=nil
                for i in (a+1)..<b{
                    let v=points[i]-p
                    let t=norm>0.0000001 ? max(0,min(1,simd_dot(v,delta)/norm)):0
                    let d=v-delta*t
                    let squared=simd_dot(d,d)
                    if squared>furthest{furthest=squared;index=i}
                }
                if let i=index{keep[i]=true;stack.append((a,i));stack.append((i,b))}
            }
            return points.enumerated().compactMap{keep[$0.offset] ? $0.element:nil}
        }
    }
}
