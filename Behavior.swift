import Foundation
func request_phase(_ tool: Bool, _ seconds: UInt32) -> Int {
    if tool {return 3}
    if seconds<4 {return 0}
    return seconds<24 ? 1:2
}
