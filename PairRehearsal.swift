import Foundation

/// The teacher sees joint observations, not a codeword-to-response dictionary.
/// Only the three displayed examples enter the curriculum. The unshown cross
/// combination is never scored here, even when its gesture appears in a trial.
struct PairTarget {
    let words:PairWords
    let right,peace:Bool
    static let examples=[
        PairTarget(words:PairWords(first:"红",second:"星"),right:false,peace:false),
        PairTarget(words:PairWords(first:"蓝",second:"星"),right:true,peace:false),
        PairTarget(words:PairWords(first:"红",second:"月"),right:false,peace:true)
    ]
    func compare(_ observed:PairJudgement)->Bool{
        observed.right==right && observed.peace==peace
    }
}

struct RehearsalSummary {
    var attempts=0
    var correct=0
    var changed=0
    var perExample=[0,0,0]
    var recent=[Bool]()
    var simulatedFrames=0
    var measuredPrograms=0
    var totalMS=0.0
}

final class PairPracticeTicket {
    private let lock=NSLock()
    private var stopped=false
    func cancel(){lock.lock();stopped=true;lock.unlock()}
    var cancelled:Bool {
        lock.lock();defer{lock.unlock()};return stopped
    }
}
