import Foundation
import PaseoKit
import PaseoProtocol

/// One workspace whose archive failed inside a batch, with the daemon's reason (or the
/// connection error). The row is already back in `workspaces` when this is returned.
public struct WorkspaceArchiveBatchFailure: Sendable, Equatable {
    public let workspaceId: String
    public let message: String

    public init(workspaceId: String, message: String) {
        self.workspaceId = workspaceId
        self.message = message
    }
}

/// The outcome of `WorkspaceDirectory.archiveWorkspacesWithUndo(_:)`.
public struct WorkspaceArchiveBatchResult: Sendable, Equatable {
    public let failures: [WorkspaceArchiveBatchFailure]

    public init(failures: [WorkspaceArchiveBatchFailure]) {
        self.failures = failures
    }

    public var allSucceeded: Bool { failures.isEmpty }
}

@MainActor
extension WorkspaceDirectory {
    // MARK: Archive a batch with undo

    /// Archives several workspaces as one undoable batch (SA15). Every row hides immediately;
    /// one snapshot set is kept for `undoArchivedWorkspaces`, so a single Undo puts the whole
    /// batch back. When the daemon cannot undo archives, each is a plain archive and no snapshot
    /// is kept.
    ///
    /// A newer archive — single or batch — replaces the previous undo window, matching upstream's
    /// single sidebar toast: only the latest batch can be undone.
    ///
    /// `forceIds` are the worktrees the user confirmed with uncommitted changes; only those
    /// requests carry `force: true` (upstream c9ec9863ba's `dirtyWorktrees` set).
    @discardableResult
    public func archiveWorkspacesWithUndo(
        _ workspaceIds: [String], forceIds: Set<String> = []
    ) async -> WorkspaceArchiveBatchResult {
        var seen = Set<String>()
        let ids = workspaceIds.filter { seen.insert($0).inserted }

        guard supportsWorkspaceArchiveUndo else {
            var failures: [WorkspaceArchiveBatchFailure] = []
            for id in ids {
                if await archiveWorkspace(id, force: forceIds.contains(id)) { continue }
                failures.append(
                    WorkspaceArchiveBatchFailure(
                        workspaceId: id,
                        message: actionError ?? "Failed to archive workspace"))
            }
            return WorkspaceArchiveBatchResult(failures: failures)
        }

        var snapshots: [WorkspaceDescriptor] = []
        var failures: [WorkspaceArchiveBatchFailure] = []
        for id in ids {
            guard let snapshot = snapshotAndRemoveWorkspace(id: id) else {
                failures.append(
                    WorkspaceArchiveBatchFailure(
                        workspaceId: id, message: "Workspace not found."))
                continue
            }
            snapshots.append(snapshot)
        }

        var undoable: [WorkspaceDescriptor] = []
        for snapshot in snapshots {
            do {
                let response = try await client.send(
                    ArchiveWorkspaceRequest(
                        workspaceId: snapshot.id,
                        force: forceIds.contains(snapshot.id) ? true : nil))
                if response.canceled == true {
                    restoreWorkspace(snapshot)
                    failures.append(
                        WorkspaceArchiveBatchFailure(
                            workspaceId: snapshot.id,
                            message: response.error ?? "The archive was canceled."))
                } else if let error = response.error {
                    restoreWorkspace(snapshot)
                    failures.append(
                        WorkspaceArchiveBatchFailure(
                            workspaceId: snapshot.id, message: error))
                } else {
                    undoable.append(snapshot)
                }
            } catch {
                restoreWorkspace(snapshot)
                failures.append(
                    WorkspaceArchiveBatchFailure(
                        workspaceId: snapshot.id, message: paseoStoreErrorText(error)))
            }
        }

        lastArchiveSnapshot = nil
        lastArchiveSnapshots = undoable
        setActionError(failures.first?.message)
        return WorkspaceArchiveBatchResult(failures: failures)
    }

    /// Undoes workspaces from the latest batch archive. Re-inserts a row when the daemon's
    /// `workspace_update` push has not re-added it by the time this returns. Returns the ones
    /// that failed; only those stay in the undo snapshot for a retry.
    @discardableResult
    public func undoArchivedWorkspaces(
        _ workspaceIds: [String]
    ) async -> [WorkspaceArchiveBatchFailure] {
        guard supportsWorkspaceArchiveUndo else {
            let message = "This daemon cannot undo archives."
            setActionError(message)
            return workspaceIds.map {
                WorkspaceArchiveBatchFailure(workspaceId: $0, message: message)
            }
        }

        let targeted = Set(workspaceIds)
        var failures: [WorkspaceArchiveBatchFailure] = []
        var kept: [WorkspaceDescriptor] = []
        for snapshot in lastArchiveSnapshots {
            guard targeted.contains(snapshot.id) else {
                kept.append(snapshot)
                continue
            }
            do {
                let response = try await client.send(
                    WorkspaceArchiveUndoRequest(workspaceId: snapshot.id))
                guard response.accepted else {
                    failures.append(
                        WorkspaceArchiveBatchFailure(
                            workspaceId: snapshot.id,
                            message: response.error ?? "The archive could not be undone."))
                    kept.append(snapshot)
                    continue
                }
                if !workspaces.contains(where: { $0.id == snapshot.id }) {
                    restoreWorkspace(snapshot)
                }
            } catch {
                failures.append(
                    WorkspaceArchiveBatchFailure(
                        workspaceId: snapshot.id, message: paseoStoreErrorText(error)))
                kept.append(snapshot)
            }
        }
        lastArchiveSnapshots = kept
        setActionError(failures.first?.message)
        return failures
    }
}
