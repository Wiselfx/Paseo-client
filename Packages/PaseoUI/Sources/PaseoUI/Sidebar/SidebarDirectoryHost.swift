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
        sidebar.directory(derivations: sidebar.sidebarDerivations())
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
    }
}
#endif
