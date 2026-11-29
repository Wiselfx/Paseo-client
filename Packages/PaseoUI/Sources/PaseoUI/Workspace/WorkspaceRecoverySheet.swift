#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// Identifies the workspace a recovery sheet was opened for, so the shell can drive it with
/// `.sheet(item:)`.
struct WorkspaceRecoveryTarget: Identifiable, Equatable {
    let workspaceId: String
    var id: String { workspaceId }
}

/// Recovery for a workspace named by a `paseo://…/workspace/<id>?open=agent:<id>` link when the
/// hydrated directory no longer lists it. Inspects first (`workspace.recovery.inspect.request`),
/// then offers Restore (recreate a deleted worktree) or Unarchive (the directory still exists)
/// through `workspace.recovery.restore.request`.
///
/// Restoring the workspace does not unarchive its agents: the host keeps them archived until the
/// user asks for each one explicitly (upstream `workspace-recovery/model.ts`, `#4736`).
struct WorkspaceRecoverySheet: View {
    let session: HostSession
    let workspaceId: String
    /// Called after the host has put the workspace back, so the shell can show it.
    var onRecovered: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    /// Created in `task`, once the view is on the main actor; a stored default keeps it out of
    /// the synthesized initializer.
    @State private var store: WorkspaceRecoveryStore? = nil

    var body: some View {
        SheetScaffold("Workspace", detents: .mediumLarge) {
            Group {
                if let store {
                    stateContent(store)
                } else {
                    LoadingState("Checking workspace…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                guard store == nil else { return }
                store = WorkspaceRecoveryStore(session: session, workspaceId: workspaceId)
            }
            // The host may still be answering `server_info` when the sheet opens; inspect again
            // as soon as the feature list says the capability is there.
            .task(id: store?.canInspect ?? false) {
                guard let store, store.canInspect else { return }
                await store.inspectIfNeeded()
            }
            .onChange(of: store?.isRecovered ?? false, initial: true) { _, recovered in
                guard recovered else { return }
                Haptics.success()
                onRecovered()
                dismiss()
            }
        }
    }

    @ViewBuilder private func stateContent(_ store: WorkspaceRecoveryStore) -> some View {
        switch store.state {
        case .idle:
            EmptyState(title: "Connect to this host to restore the workspace.")
        case .checking:
            LoadingState("Checking workspace…")
        case .needsHostUpgrade:
            EmptyState(
                systemImage: "arrow.up.circle",
                title: "Update your host to restore this workspace")
        case .recoverable(let recovery, let phase, let error):
            VStack(spacing: Space.lg) {
                Spacer(minLength: 0)
                VStack(spacing: Space.sm) {
                    if phase == .restoring {
                        ProgressView()
                            .controlSize(.regular)
                            .tint(Palette.secondaryInk)
                    } else {
                        Image(systemName: "archivebox")
                            .font(.glyph(.xlarge, weight: .light))
                            .foregroundStyle(Palette.tertiaryInk)
                            .accessibilityHidden(true)
                    }
                    Text(phase == .restoring ? "Restoring workspace" : "Workspace archived")
                        .font(.paseo(.title, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.center)
                    Text(description(for: recovery))
                        .font(.paseo(.callout))
                        .foregroundStyle(Palette.secondaryInk)
                        .multilineTextAlignment(.center)
                }
                if let error {
                    InlineBanner(.failure, title: error)
                        .accessibilityIdentifier("workspace-recovery-error")
                }
                Button(phase == .restoring ? "Restoring…" : actionTitle(for: recovery, phase: phase)) {
                    restore(store)
                }
                .buttonStyle(.paseoPrimary(isWorking: phase == .restoring))
                .disabled(phase == .restoring)
                .accessibilityIdentifier("workspace-recovery-action")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.lg)
        case .unsupportedAction:
            EmptyState(
                systemImage: "exclamationmark.triangle",
                title: "Update Paseo to recover this workspace.")
        case .unavailable(let unavailable):
            EmptyState(
                systemImage: "archivebox",
                title: "Workspace unavailable",
                message: unavailable.message)
        case .inspectionFailed(let error):
            EmptyState(
                systemImage: "exclamationmark.triangle",
                title: "Couldn't check workspace",
                message: error,
                action: (title: "Try again", run: { retry(store) }))
        }
    }

    private func description(for recovery: WorkspaceRecoveryState.Recoverable) -> String {
        guard recovery.action == "restore" else {
            return "\(recovery.workspaceName) is archived. Unarchive it to open it again."
        }
        guard let branch = recovery.branch, !branch.isEmpty else {
            return "Restore \(recovery.workspaceName) to return to its agents."
        }
        return "Restore \(recovery.workspaceName) to return to its agents. "
            + "Its worktree will use branch \(branch)."
    }

    private func actionTitle(
        for recovery: WorkspaceRecoveryState.Recoverable,
        phase: WorkspaceRecoveryPhase
    ) -> String {
        if phase == .failed { return "Retry" }
        return recovery.action == "restore" ? "Restore" : "Unarchive"
    }

    private func restore(_ store: WorkspaceRecoveryStore) {
        Task { await store.restore() }
    }

    private func retry(_ store: WorkspaceRecoveryStore) {
        Task { await store.retryInspection() }
    }
}
#endif
