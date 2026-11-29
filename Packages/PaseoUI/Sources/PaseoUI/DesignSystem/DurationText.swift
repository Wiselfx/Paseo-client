#if canImport(UIKit)
import SwiftUI

/// "Worked for 4s", "Worked for 2m 10s".
///
/// Matches upstream's `formatDuration` (`utils/time.ts`): whole seconds floor rather
/// than round, and a whole-hour duration drops the empty minute part.
enum DurationText {
    static func workedFor(_ seconds: TimeInterval) -> String {
        "Worked for \(short(seconds))"
    }

    static func short(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0s" }
        let total = Int(seconds)
        if total < 60 { return "\(total)s" }
        let minutes = total / 60
        if minutes < 60 {
            let rest = total % 60
            return rest == 0 ? "\(minutes)m" : "\(minutes)m \(rest)s"
        }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }
}
#endif
