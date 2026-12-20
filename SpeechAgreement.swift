import Foundation

/// Only used after final decoding. The two decodes share audio, so agreement
/// is a consistency check, not an independent estimate of confidence.
enum SpeechAgreement {
    static func key(_ raw:String)->String? {
        guard raw.utf8.count<180 else{return nil}
        let s=raw.precomposedStringWithCompatibilityMapping.lowercased()
        guard !s.isEmpty,s.allSatisfy({ $0.isLetter || $0.isWhitespace && !$0.isNewline || "，,。.'’".contains($0) }) else{return nil}
        return s.filter{$0.isLetter}
    }
}
