#if canImport(UIKit)
import PaseoStore

/// The Schedules list filter: runnable schedules (active or paused) versus ended ones (expired,
/// finished, or whose agent target is gone). Mirrors the web app's Active / Ended control, and
/// reads the derived state rather than the daemon's raw status.
enum ScheduleFilter: String, CaseIterable, Identifiable {
    case active, ended

    var id: String { rawValue }

    var title: String {
        switch self {
        case .active: "Active"
        case .ended: "Ended"
        }
    }

    func includes(_ state: ScheduleState) -> Bool {
        state.isEnded == (self == .ended)
    }
}
#endif
