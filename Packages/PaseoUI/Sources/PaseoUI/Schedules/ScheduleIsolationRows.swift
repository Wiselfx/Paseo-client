#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The editor's Isolation rows: run in the project's own directory, or give each run its own
/// worktree. Upstream offers exactly these two choices, and only for a git project on a host
/// that can create worktrees. The editor shows the rows under that same condition; the value
/// sent to the daemon is the one checked here.
struct ScheduleIsolationRows: View {
    @Binding var isolation: ScheduleIsolation

    var body: some View {
        ListRow(
            title: "Project directory",
            systemImage: "folder",
            accessory: .checkmark(isolation != .worktree),
            action: { isolation = .local }
        )
        .panelRow()
        .accessibilityIdentifier("schedule.isolation.local")
        .paseoFeedback(.selection, trigger: isolation)
        ListRow(
            title: "New worktree",
            systemImage: "arrow.triangle.branch",
            accessory: .checkmark(isolation == .worktree),
            action: { isolation = .worktree }
        )
        .panelRow()
        .accessibilityIdentifier("schedule.isolation.worktree")
    }
}
#endif
