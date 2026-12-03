#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The sidebar's workspace archive flow (M2.10 + PLAN §RH): a worktree risk check first, then
/// either the undo toast or the confirmation a host without undo needs — never both.
///
/// SA15 adds the bulk half: the selection bar archives every checked workspace in one batch,
/// with one risk confirmation for the worktrees among them and one Undo for the batch.
@MainActor
@Observable
final class WorkspaceArchiveActions {
    /// Set only when the host can't undo an archive: then a confirmation guards it instead.
    var pendingConfirmation: WorkspaceDescriptor?
    /// Set when a worktree-kind workspace has uncommitted or unpushed changes.
    var pendingWarning: WorktreeArchiveWarning?
    /// Set when a batch contains worktrees with uncommitted or unpushed changes.
    var pendingBulkWarning: BulkArchiveWarning?
    /// Worktrees whose archive is waiting on the host's checkout check. The row shows its quiet
    /// pending style until the answer (warning shown, archive starts, or the read fails); a
    /// repeat request for the same workspace is ignored meanwhile (upstream 7454db9b0d).
    private(set) var pendingConfirmationIds: Set<String> = []
    /// Workspaces with a risk check or the archive request itself in flight. The row dims and
    /// shows its pending spinner while this holds its id, and a repeat tap is ignored.
    private(set) var workingIds: Set<String> = []
    /// Test seam: how a worktree's risk is read. Nil uses the live checkout and git stores.
    @ObservationIgnored var worktreeRiskCheck:
        ((WorkspaceDescriptor, HostSession) async -> WorktreeArchiveRisk?)?
    /// True while the bulk flow runs: the selection bar's two buttons stay disabled.
    private(set) var isBulkArchiving = false
    /// Called after a successful archive. The workspace panel closes itself through it; the
    /// sidebar leaves it unset.
    var onArchived: ((WorkspaceDescriptor) -> Void)?

    /// Entry point for the sidebar's "Archive workspace".
    func request(_ workspace: WorkspaceDescriptor, session: HostSession, toast: ToastCenter?) {
        let id = workspace.id
        // One check per workspace at a time: a slow host must not turn repeat taps into reads.
        guard !workingIds.contains(id), !pendingConfirmationIds.contains(id) else { return }
        guard workspace.workspaceKind == .worktree else {
            continueFlow(workspace, session: session, toast: toast)
            return
        }
        workingIds.insert(id)
        pendingConfirmationIds.insert(id)
        Task { @MainActor in
            let check =
                worktreeRiskCheck ?? { workspace, session in
                    await Self.worktreeRisk(workspace, session: session)
                }
            let risk = await check(workspace, session)
            pendingConfirmationIds.remove(id)
            workingIds.remove(id)
            if let risk {
                pendingWarning = WorktreeArchiveWarning(workspace: workspace, risk: risk)
            } else {
                continueFlow(workspace, session: session, toast: toast)
            }
        }
    }

    /// The user dismissed a worktree warning without archiving: the row is interactive again.
    func cancelWarning() {
        guard let warning = pendingWarning else { return }
        pendingWarning = nil
        pendingConfirmationIds.remove(warning.workspace.id)
    }

    /// The destructive button of the "Archive worktree?" confirmation. A confirmed dirty
    /// worktree asks the host to force-remove; any other warning archives without force.
    func confirmWarning(session: HostSession, toast: ToastCenter?) {
        guard let warning = pendingWarning else { return }
        pendingWarning = nil
        archive(
            warning.workspace, force: warning.risk.isDirty, session: session, toast: toast)
    }

    /// The destructive button of the "Archive workspace?" confirmation.
    func confirmPending(session: HostSession, toast: ToastCenter?) {
        guard let workspace = pendingConfirmation else { return }
        pendingConfirmation = nil
        archive(workspace, session: session, toast: toast)
    }

    // MARK: Bulk (SA15)

    /// Entry point for the selection bar's Archive button. Reads every selected worktree's risk
    /// first; a risky batch waits for the confirmation and keeps select mode up if it is canceled.
    func requestBulk(
        _ workspaces: [WorkspaceDescriptor], session: HostSession, toast: ToastCenter?,
        selection: WorkspaceSelection
    ) {
        guard !isBulkArchiving, !workspaces.isEmpty else { return }
        isBulkArchiving = true
        selection.setArchiving(true)
        Task { @MainActor in
            var risks: [BulkArchiveRisk] = []
            for workspace in workspaces where workspace.workspaceKind == .worktree {
                if let risk = await Self.worktreeRisk(workspace, session: session) {
                    risks.append(
                        BulkArchiveRisk(
                            id: workspace.id, name: Self.title(workspace),
                            reason: risk.message, force: risk.isDirty))
                }
            }
            guard risks.isEmpty else {
                pendingBulkWarning = BulkArchiveWarning(workspaces: workspaces, risks: risks)
                isBulkArchiving = false
                selection.setArchiving(false)
                return
            }
            await archiveBatch(
                workspaces, session: session, toast: toast, selection: selection)
        }
    }

    /// The destructive button of the bulk confirmation.
    func confirmBulkWarning(
        session: HostSession, toast: ToastCenter?, selection: WorkspaceSelection?
    ) {
        guard let warning = pendingBulkWarning else { return }
        pendingBulkWarning = nil
        // Own the batch synchronously: the bar is still on screen behind the dismissing dialog,
        // and the dismiss callback and a second tap must not start another one. The Task below
        // then closes select mode at `archiveBatch`'s start, like upstream's `onArchiveStarted`.
        isBulkArchiving = true
        selection?.setArchiving(true)
        let forceIds = Set(warning.risks.filter(\.force).map(\.id))
        Task { @MainActor in
            await archiveBatch(
                warning.workspaces, forceIds: forceIds, session: session, toast: toast,
                selection: selection)
        }
    }

    /// The bulk confirmation's cancel (and any other dismissal): keep select mode up, as upstream
    /// does when a risky confirmation is declined.
    func cancelBulkWarning(selection: WorkspaceSelection?) {
        guard pendingBulkWarning != nil else { return }
        pendingBulkWarning = nil
        isBulkArchiving = false
        selection?.setArchiving(false)
    }

    // MARK: Flow

    /// Undo toast when the host supports it, else the confirmation dialog.
    private func continueFlow(
        _ workspace: WorkspaceDescriptor, session: HostSession, toast: ToastCenter?
    ) {
        if session.workspaceDirectory.supportsWorkspaceArchiveUndo {
            archive(workspace, session: session, toast: toast)
        } else {
            pendingConfirmation = workspace
        }
    }

    /// Archives the workspace and surfaces the outcome: an Undo toast when the host can undo,
    /// the plain confirmation otherwise. `force` is set only for a confirmed dirty worktree.
    private func archive(
        _ workspace: WorkspaceDescriptor, force: Bool = false, session: HostSession,
        toast: ToastCenter?
    ) {
        let directory = session.workspaceDirectory
        let supportsUndo = directory.supportsWorkspaceArchiveUndo
        let workspaceId = workspace.id
        let name = Self.title(workspace)
        guard workingIds.insert(workspaceId).inserted else { return }
        Task {
            let archived = await directory.archiveWorkspaceWithUndo(workspaceId, force: force)
            workingIds.remove(workspaceId)
            guard archived else {
                Haptics.failure()
                toast?.show(directory.actionError ?? "Couldn't archive the workspace.")
                return
            }
            Haptics.success()
            onArchived?(workspace)
            guard supportsUndo else {
                toast?.show("Archived \(name)")
                return
            }
            toast?.show("Archived \(name)", undo: {
                Task {
                    let undone = await directory.undoArchive(workspaceId)
                    guard !undone else { return }
                    Haptics.failure()
                    toast?.show(directory.actionError ?? "Couldn't undo the archive.")
                }
            })
        }
    }

    /// Archives the batch as one store call and surfaces one outcome: a single Undo window for
    /// every success, or the first failure when nothing archived. Select mode closes before the
    /// rows hide, like upstream's `onArchiveStarted`.
    private func archiveBatch(
        _ workspaces: [WorkspaceDescriptor], forceIds: Set<String> = [],
        session: HostSession, toast: ToastCenter?, selection: WorkspaceSelection?
    ) async {
        isBulkArchiving = true
        selection?.exit()
        let directory = session.workspaceDirectory
        let workspaceIds = workspaces.map(\.id)
        workingIds.formUnion(workspaceIds)
        let result = await directory.archiveWorkspacesWithUndo(workspaceIds, forceIds: forceIds)
        workingIds.subtract(workspaceIds)
        isBulkArchiving = false

        let failures = result.failures
        let archived = workspaceIds.count - failures.count
        guard archived > 0 else {
            Haptics.failure()
            toast?.show(Self.failureMessage(failures, fallback: directory.actionError))
            return
        }
        // A partly failed batch is still a failure the person must notice; only a clean batch
        // succeeds.
        if failures.isEmpty { Haptics.success() } else { Haptics.failure() }
        let message =
            failures.isEmpty
            ? Self.archivedMessage(count: archived)
            : Self.failureMessage(failures, fallback: directory.actionError)
        // Legacy hosts have no undo RPC; the rows are already archived, so no Undo button.
        guard directory.supportsWorkspaceArchiveUndo else {
            toast?.show(message)
            return
        }
        let undoneIds = workspaceIds.filter { id in
            !failures.contains { $0.workspaceId == id }
        }
        toast?.show(message, undo: {
            Task {
                let undoFailures = await directory.undoArchivedWorkspaces(undoneIds)
                guard !undoFailures.isEmpty else { return }
                toast?.show(directory.actionError ?? "Couldn't undo the archive.")
            }
        })
    }

    /// "Workspace archived" for one, "N workspaces archived" for a batch (upstream's strings).
    private static func archivedMessage(count: Int) -> String {
        count == 1 ? "Workspace archived" : "\(count) workspaces archived"
    }

    /// The daemon's own reason for a single failure; the plural count for several (upstream's
    /// `sidebar.workspace.toasts.archiveMultipleFailed`).
    private static func failureMessage(
        _ failures: [WorkspaceArchiveBatchFailure], fallback: String?
    ) -> String {
        if failures.count > 1 { return "Failed to archive \(failures.count) workspaces" }
        if let message = failures.first?.message, !message.isEmpty { return message }
        return fallback ?? "Failed to archive the workspace."
    }

    /// The workspace title, or the branch when there is no title — the row's own wording.
    private static func title(_ workspace: WorkspaceDescriptor) -> String {
        if let title = workspace.title,
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return title
        }
        return workspace.branch ?? workspace.name
    }

    // MARK: Worktree risk

    /// The warning for archiving a worktree, or nil when it is safe and no confirmation is due.
    ///
    /// Reads checkout status (T11). Fails closed: an unreadable status warns with a generic
    /// line rather than archiving silently, but never forces — only a confirmed dirty checkout
    /// does. Unpushed commits are `aheadOfOrigin` (vs the upstream ref), falling back to
    /// `aheadBehind` (vs the base ref) when the branch has no upstream — otherwise a
    /// never-pushed branch would look clean. The file count is the working-tree diff's (T11);
    /// when it can't be loaded the line is "Uncommitted changes". The mapping lives in
    /// `WorktreeArchiveRisk` so the force decision is unit-testable.
    private static func worktreeRisk(
        _ workspace: WorkspaceDescriptor, session: HostSession
    ) async -> WorktreeArchiveRisk? {
        let checkout = session.checkout(for: workspace)
        await checkout.loadStatus()
        guard let status = checkout.status else {
            return WorktreeArchiveRisk(kind: workspace.workspaceKind, status: nil)
        }
        let files =
            status.isDirty == true
            ? await uncommittedFileCount(checkout: checkout, session: session) : nil
        return WorktreeArchiveRisk(
            kind: workspace.workspaceKind,
            status: WorktreeArchiveRisk.Status(
                isDirty: status.isDirty,
                aheadOfOrigin: status.aheadOfOrigin,
                aheadBehind: status.aheadBehind?.ahead,
                uncommittedFiles: files))
    }

    /// The working-tree diff's file count (T11), or nil when it can't be determined.
    /// Loads the working diff fresh: a snapshot left by the Changes page may be a
    /// "vs base" comparison, whose file count is not uncommitted work. On the binary
    /// pipeline the files arrive asynchronously, so a fresh load may have no count yet —
    /// nil, and the caller falls back to "Uncommitted changes". The load also leaves the
    /// Changes page on the working-tree comparison.
    private static func uncommittedFileCount(
        checkout: CheckoutStore, session: HostSession
    ) async -> Int? {
        let extras = session.gitExtras.workspace(for: checkout)
        await extras.loadWorkingDiff()
        if extras.diffTooLarge { return nil }
        switch extras.diffPhase {
        case .loading, .failed, .idle: return nil
        case .ready: return extras.filesChanged > 0 ? extras.filesChanged : nil
        }
    }
}
#endif
