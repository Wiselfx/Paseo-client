#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The directory (projects, date groups, pinned, rows) in a child of the sidebar, so the
/// agent and workspace lists it reads re-run this body only; the sidebar's header, navigation, footer,
/// sheets and dialogs do not re-evaluate when an agent or workspace changes (R-1).
struct SidebarDirectoryHost: View {
    let sidebar: PaseoSidebar

    var body: some View {
        let _ = PaseoPerf.body("SidebarDirectory")
        // The rows the directory actually shows: a hidden workspace or one outside the label
        // filter is gone from the list, so it must leave the selection too (upstream reconciles
        // against its filtered entries map). The predicate is the one `sortedGroups`, the date
        // buckets and the pinned section render with, so a filter change re-runs this body.
        let visibleIds = sidebar.session.workspaceDirectory.workspaces
            .filter { sidebar.isVisible($0) && sidebar.matchesLabelFilter($0) }
            .map(\.id)
        sidebar.directory(derivations: sidebar.sidebarDerivations())
            // A workspace archived elsewhere (or filtered out) leaves the selection behind it;
            // upstream reconciles the store on every visible-list change too (SA15).
            .onChange(of: visibleIds, initial: true) { _, ids in
                sidebar.selection.reconcile(available: Set(ids))
            }
    }
}
#endif
