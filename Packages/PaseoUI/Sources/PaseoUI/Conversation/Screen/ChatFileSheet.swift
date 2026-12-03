#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// The file-viewer sheet: the agent's workspace resolved to a checkout, with a fallback while the
/// workspace directory has not loaded. Reads `store.agent` and `session.workspaceDirectory` here,
/// so `ChatSheets` itself does not depend on them.
struct ChatFileSheet: View {
    let store: ConversationStore
    let session: HostSession
    let controller: ChatController

    var body: some View {
        if let agent = store.agent,
            let workspaceId = agent.workspaceId,
            let workspace = session.workspaceDirectory.workspace(id: workspaceId)
        {
            NavigationStack {
                WorkspaceFileViewer(
                    checkout: session.checkout(for: workspace),
                    relPath: controller.openFilePath ?? "",
                    onBack: { controller.openFilePath = nil },
                    backLabel: "Files",
                    lineTarget: controller.openFileLine)
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.hidden)
        } else if !session.workspaceDirectory.hasLoaded,
            session.workspaceDirectory.error == nil
        {
            // The directory fetch is still pending: a spinner, not an error. `LoadingState`
            // waits 0.3 s, so a fast load never flashes.
            LoadingState()
                .presentationDetents(SheetDetents.mediumLarge.presentationDetents)
                .presentationDragIndicator(SheetDetents.mediumLarge.dragIndicator)
        } else {
            EmptyState(
                systemImage: "exclamationmark.triangle", title: "Workspace not available",
                message: nil,
                action: (title: "Close", run: { controller.openFilePath = nil }))
                // It grows with its content at large text sizes instead of clipping in a
                // fixed 240 pt box.
                .presentationDetents(SheetDetents.mediumLarge.presentationDetents)
                .presentationDragIndicator(SheetDetents.mediumLarge.dragIndicator)
        }
    }
}
#endif
