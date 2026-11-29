#if canImport(UIKit)
import PaseoStore

/// What a sidebar row reports about a change request's CI, reduced to the three states a row can
/// show. Mirrors upstream `selectCheckSummary` in
/// `packages/app/src/components/sidebar/workspace-meta-row/check-summary.ts`.
struct SidebarCheckSummary: Equatable {
    enum State: Equatable {
        case passed, failed, running
    }

    let state: State
    let completed: Int
    let total: Int

    /// Failure wins over progress: a run with one failed check needs the user now, and a ring
    /// still filling says "wait". Individual checks are the only source of a fraction; when the
    /// directory carries only `checksStatus`, the summary degrades to empty-or-full.
    static func select(
        _ pullRequest: WorkspaceGitHubRuntime.WorkspacePullRequest?
    ) -> SidebarCheckSummary? {
        guard let pullRequest else { return nil }
        if let checks = pullRequest.checks, !checks.isEmpty {
            var completed = 0
            var failed = false
            for check in checks {
                if check.status == "failure" { failed = true }
                if !isPending(check.status) { completed += 1 }
            }
            let total = checks.count
            if failed {
                return SidebarCheckSummary(state: .failed, completed: total, total: total)
            }
            if completed == total {
                return SidebarCheckSummary(state: .passed, completed: total, total: total)
            }
            return SidebarCheckSummary(state: .running, completed: completed, total: total)
        }
        switch pullRequest.checksStatus {
        case "success": return SidebarCheckSummary(state: .passed, completed: 1, total: 1)
        case "failure": return SidebarCheckSummary(state: .failed, completed: 1, total: 1)
        case "pending": return SidebarCheckSummary(state: .running, completed: 0, total: 1)
        default: return nil
        }
    }

    /// Upstream `mapCheckStatus` folds unknown verbs into "pending", so only the four terminal
    /// words count as finished here.
    private static func isPending(_ status: String) -> Bool {
        !["success", "failure", "skipped", "cancelled"].contains(status)
    }
}
#endif
