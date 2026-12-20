import Foundation

/// Experimental category suggestion for three distinct, explicitly reviewed
/// captures. No user identity, ownership, or particular physical object is inferred.
/// A caller must supply thresholds validated for its own camera and category set.
struct ObjectCategoryCandidate {
    struct FrameRank {
        let category:String,distance:Float,margin:Float
    }
    struct ReviewFrame {
        // Caller supplies monotonically increasing independent capture sequence IDs.
        let captureSequence:UInt64
        let captured:ObjectFeatureExtractor.Result
    }
    struct Suggestion {
        let category:String,medianDistance:Float,medianMargin:Float
        var tentativeText:String {"看起来像你示范过的「\(category)」这一类物品。可以再确认一下。"}
    }
    static func consensus(_ frames:[FrameRank],thresholds:ObjectThresholds)->Suggestion? {
        guard frames.count==3,let first=frames.first,
              frames.allSatisfy({$0.category==first.category && (0...2).contains($0.distance) && (0...2).contains($0.margin)}),
              (0...2).contains(thresholds.distance),(0...2).contains(thresholds.margin) else{return nil}
        let d=frames.map(\.distance).sorted()[1],m=frames.map(\.margin).sorted()[1]
        guard d<=thresholds.distance,m>=thresholds.margin else{return nil}
        return Suggestion(category:first.category,medianDistance:d,medianMargin:m)
    }
    static func query(_ views:[ReviewFrame],memory:ObjectMemory,explicitQuery:Bool,thresholds:ObjectThresholds)->Suggestion? {
        guard explicitQuery,views.count==3,views[0].captureSequence<views[1].captureSequence,
              views[1].captureSequence<views[2].captureSequence else{return nil}
        let ranks=views.compactMap{ sample -> FrameRank? in
            guard let match=memory.closest(sample.captured.feature),let margin=match.margin else{return nil}
            return FrameRank(category:match.name,distance:match.distance,margin:margin)
        }
        return consensus(ranks,thresholds:thresholds)
    }
}
