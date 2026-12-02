import PaseoStore
import SwiftUI

/// The archive flow's destructive confirmations, attached by every surface that offers
/// "Archive workspace" (the sidebar row menu and the workspace panel's actions menu), so the
/// copy and the order can't drift. SA15 adds the batch confirmation: one line per risky
/// worktree, or the single-worktree copy when only one workspace is being archived.
struct WorkspaceArchiveDialogs: ViewModifier {
    let archive: WorkspaceArchiveActions
    let session: HostSession
    var selection: WorkspaceSelection? = nil
    @Environment(\.toast) private var toast

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "Archive worktree?",
                item: Bindable(archive).pendingWarning,
                titleVisibility: .visible
            ) { _ in
                Button("Archive", role: .destructive) {
                    archive.confirmWarning(session: session, toast: toast)
                }
                Button("Cancel", role: .cancel) { archive.cancelWarning() }
            } message: { warning in
                Text(warning.message)
            }
            .confirmationDialog(
                bulkTitle,
                isPresented: bulkPresented,
                titleVisibility: .visible
            ) {
                Button("Archive", role: .destructive) {
                    archive.confirmBulkWarning(
                        session: session, toast: toast, selection: selection)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(bulkMessage)
            }
            .confirmationDialog(
                "Archive workspace?",
                item: Bindable(archive).pendingConfirmation,
                titleVisibility: .visible
            ) { _ in
                Button("Archive", role: .destructive) {
                    archive.confirmPending(session: session, toast: toast)
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Its agents and terminals stop. This host can't undo an archive.")
            }
    }

    private var bulkTitle: String {
        archive.pendingBulkWarning?.title ?? "Archive workspaces?"
    }

    private var bulkMessage: String {
        archive.pendingBulkWarning?.message ?? ""
    }

    private var bulkPresented: Binding<Bool> {
        Binding(
            get: { archive.pendingBulkWarning != nil },
            set: { presented in
                guard !presented else { return }
                archive.cancelBulkWarning(selection: selection)
            })
    }
}

extension View {
    func workspaceArchiveDialogs(
        _ archive: WorkspaceArchiveActions, session: HostSession,
        selection: WorkspaceSelection? = nil
    ) -> some View {
        modifier(
            WorkspaceArchiveDialogs(archive: archive, session: session, selection: selection))
    }
}
