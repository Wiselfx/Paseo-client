#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// How a schedule's derived state reads on the design system's `StatePill`. One mapping, used by
/// the list row and the detail hero, so the two never drift.
extension ScheduleState {
    var label: String {
        switch self {
        case .active: "Active"
        case .paused: "Paused"
        case .expired: "Expired"
        case .finished: "Finished"
        case .targetGone: "Target gone"
        case .unknown: "Unknown"
        }
    }

    var tone: StatePill.Tone {
        switch self {
        case .active: .success
        case .paused: .warning
        case .expired, .finished, .unknown: .neutral
        case .targetGone: .failure
        }
    }
}
#endif
