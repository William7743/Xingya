import Foundation

/// Only an explicit Save persists aggregate motor coefficients. The original
/// sentences, waypoints, motor trials, session notes and sensors stay out.
struct ArmJournal:Codable {
    let schema:Int
    let calibration:ArmStudyData
    let correction:ArmReflex
    let completed:Int
    init(_ model:ArmStudyData,_ adjustments:ArmReflex,_ total:Int) {
        schema=1;calibration=model;correction=adjustments;completed=total
    }
    var valid:Bool {
        schema==1 && calibration.usable && correction.isValid &&
            (0...5000000).contains(completed) && correction.updates<=100*completed
    }
    static func decode(_ bytes:Data)throws->ArmJournal {
        guard bytes.count<=65536 else{throw ObjectMemoryError.corrupt}
        let saved=try JSONDecoder().decode(Self.self,from:bytes)
        guard saved.valid else {throw ObjectMemoryError.corrupt}
        return saved
    }
    func serialize()throws->Data {
        guard valid else{throw ObjectMemoryError.corrupt}
        let result=try JSONEncoder().encode(self)
        guard result.count<=65536 else{throw ObjectMemoryError.corrupt}
        return result
    }
}
