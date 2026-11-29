#if canImport(UIKit)
import PaseoStore

/// The one running service a row reports, by name. Mirrors upstream
/// `selectWorkspaceServiceSummary` in
/// `packages/app/src/components/sidebar/workspace-meta-row/service-summary.ts`.
///
/// Services only: a plain command that starts and finishes on its own says nothing about whether
/// the workspace is up. A failing service wins over a healthy one because it is the only state on
/// the line the user would act on.
struct SidebarServiceSummary: Equatable {
    let name: String
    let unhealthy: Bool

    static func select(_ scripts: [WorkspaceScript]) -> SidebarServiceSummary? {
        var firstHealthy: SidebarServiceSummary?
        for script in scripts where script.lifecycle == .running && script.type == .service {
            let summary = SidebarServiceSummary(
                name: script.scriptName, unhealthy: script.health == .unhealthy)
            if summary.unhealthy { return summary }
            if firstHealthy == nil { firstHealthy = summary }
        }
        return firstHealthy
    }
}
#endif
