#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The directory (projects, status or date groups, pinned, rows) in a child of the sidebar, so the
/// agent and workspace lists it reads re-run this body only; the sidebar's header, navigation, footer,
/// sheets and dialogs do not re-evaluate when an agent or workspace changes (R-1).
struct SidebarDirectoryHost: View {
    let sidebar: PaseoSidebar

    var body: some View {
        let _ = PaseoPerf.body("SidebarDirectory")
        // The rows the directory actually shows: a hidden workspace or one outside the label
        // or project filter is gone from the list, so it must leave the selection too (upstream
        // reconciles against its filtered entries map). The predicate is the one `sortedGroups`,
        // the date buckets and the pinned section render with, so a filter change re-runs this body.
        let derivations = sidebar.sidebarDerivations()
        let visibleIds = sidebar.session.workspaceDirectory.workspaces
            .filter {
                sidebar.isVisible($0) && sidebar.matchesLabelFilter($0)
                    && sidebar.matchesProjectFilter($0, keys: derivations.projectFilterKeys)
            }
            .map(\.id)
        sidebar.directory(derivations: derivations)
            // A label renamed or deleted elsewhere must stop filtering instead of emptying the
            // sidebar. `reconcileLabelFilter` gates on `.ready`, so a still-loading catalog
            // cannot erase the stored choice. Both hooks are needed: the catalog may become
            // authoritative without its contents changing (an empty catalog).
            .onChange(of: sidebar.session.labels.labels, initial: true) { _, labels in
                sidebar.reconcileLabelFilter(available: labels)
            }
            .onChange(of: sidebar.session.labels.phase) { _, _ in
                sidebar.reconcileLabelFilter(available: sidebar.session.labels.labels)
            }
            // A workspace archived elsewhere (or filtered out) leaves the selection behind it;
            // upstream reconciles the store on every visible-list change too (SA15).
            .onChange(of: visibleIds, initial: true) { _, ids in
                sidebar.selection.reconcile(available: Set(ids))
            }
    }
}
#endif
